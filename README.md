# Sistema de Reserva de Salas e Laboratórios

Projeto da disciplina de Banco de Dados. A aplicação web (Python + Flask + psycopg) é só uma casca: **toda regra de negócio está no PostgreSQL**. Conflito de horário, limite de reservas, capacidade, duração, auditoria e permissões ficam em constraints, triggers, functions, views e roles. A aplicação lê views, chama functions e repassa ao usuário a mensagem de erro que o banco devolve. Não há ORM: todo o SQL está escrito à mão.

## Como rodar

Requisitos: PostgreSQL 13+ (com o `psql`) e Python 3.10+.

```powershell
# 1. Banco (como superusuário). Os scripts esperam um banco recém-criado.
psql -U postgres -c "CREATE DATABASE reservas"
Get-ChildItem sql\0[1-5]*.sql | ForEach-Object { psql -U postgres -d reservas -v ON_ERROR_STOP=1 -f $_ }
psql -U postgres -d reservas -f sql/07_indices.sql      # cria os índices e mostra o EXPLAIN antes/depois

# 2. Aplicação (conecta como a role restrita app_reservas)
pip install -r requirements.txt
python app.py                                           # http://127.0.0.1:5000
```

No Linux/macOS, troque a linha do `Get-ChildItem` por `for f in sql/0[1-5]*.sql; do psql -U postgres -d reservas -v ON_ERROR_STOP=1 -f "$f"; done`.

Se o PostgreSQL não estiver em `localhost:5432`, defina `DATABASE_URL` (padrão: `postgresql://app_reservas:app_reservas@localhost:5432/reservas`).

### Testes e demonstrações

```powershell
python testes.py                 # confere cada regra de negócio e as permissões da role (desfaz tudo no final)
python demo_concorrencia.py      # duas sessões simultâneas disputando o mesmo horário
psql -U postgres -d reservas -f sql/06_consultas.sql   # 5 consultas analíticas
```

## Funcionalidades da aplicação

| Tela | O que faz no banco |
|---|---|
| **Agenda** | `SELECT ... FROM v_agenda_dia WHERE sala_id = ? AND dia = ?` |
| **Reservar** | `SELECT criar_reserva(usuario, sala, inicio, fim, participantes, motivo)` |
| **Minhas reservas → Cancelar** | lista `v_reservas_usuario` e chama `SELECT cancelar_reserva(reserva, usuario)` |
| **Ocupação** | `SELECT ... FROM mv_ocupacao_mensal WHERE mes = ?`; o botão chama `atualizar_ocupacao()` (REFRESH) |

A escolha do usuário é feita por uma lista, porque não há login, que não faz parte do escopo.

## Onde está cada requisito

| Requisito | Arquivo |
|---|---|
| DER conceitual e lógico, justificativa da 3FN, ON DELETE justificado | [docs/modelagem.md](docs/modelagem.md) |
| 6 tabelas, PK, FK, UNIQUE, NOT NULL, CHECK, 3 ENUMs, 1 DOMAIN | [sql/01_schema.sql](sql/01_schema.sql) |
| `EXCLUDE USING gist` com `tstzrange` (sem sobreposição) | [sql/01_schema.sql](sql/01_schema.sql), constraint `sem_conflito` |
| Trigger de auditoria (inserção, alteração, cancelamento, exclusão) | [sql/02_funcoes_triggers.sql](sql/02_funcoes_triggers.sql), `trg_auditar_reserva` |
| Trigger de regra de negócio (máx. 3 reservas futuras, máx. 4h, capacidade) | [sql/02_funcoes_triggers.sql](sql/02_funcoes_triggers.sql), `trg_regras_reserva` |
| `criar_reserva(...)`, `cancelar_reserva(...)`, `taxa_ocupacao(sala, mes)` com `RAISE EXCEPTION` | [sql/02_funcoes_triggers.sql](sql/02_funcoes_triggers.sql) |
| Views `v_agenda_dia`, `v_reservas_usuario` e materialized view `mv_ocupacao_mensal` | [sql/03_views.sql](sql/03_views.sql) |
| Role `app_reservas`: só EXECUTE nas functions e SELECT nas views | [sql/04_seguranca.sql](sql/04_seguranca.sql) |
| Carga com `generate_series`/`random()`: 20 salas, 8 recursos, 200 usuários, ~15 mil reservas | [sql/05_carga.sql](sql/05_carga.sql) |
| 5 consultas analíticas (JOIN, GROUP BY/HAVING, subconsulta, CTE, RANK/LAG) | [sql/06_consultas.sql](sql/06_consultas.sql) |
| 2 índices com EXPLAIN ANALYZE antes/depois e análise | [sql/07_indices.sql](sql/07_indices.sql), [docs/indices.md](docs/indices.md) |
| Duas sessões simultâneas: roteiro e resultado | [docs/concorrencia.md](docs/concorrencia.md), [demo_concorrencia.py](demo_concorrencia.py) |

## Regras de negócio (todas no banco)

- Uma sala não pode ter duas reservas **ativas** com horários sobrepostos. Garantido pela constraint `EXCLUDE`, que funciona mesmo com acessos simultâneos.
- Uma reserva dura no máximo **4 horas**.
- O número de participantes não pode passar da **capacidade** da sala.
- Cada usuário pode ter no máximo **3 reservas ativas futuras**.
- Não se reserva no passado. Só o dono cancela, e só antes de a reserva começar. O cancelamento é lógico (`status = 'CANCELADA'`) e preserva o histórico.
- Toda escrita em `reserva` é registrada em `log_reserva`, com o status antes e depois e o usuário do banco que fez a operação.

## Estrutura

```
app.py                  aplicação Flask (rotas finas, só SQL)
templates/              HTML das 4 telas
sql/01..07              scripts do banco, na ordem de execução
docs/                   modelagem, índices e concorrência
testes.py               testes das regras (assert)
demo_concorrencia.py    demonstração com duas sessões
```
