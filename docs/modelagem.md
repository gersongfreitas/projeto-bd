# Modelagem

## DER conceitual

Entidades e relacionamentos, sem detalhes de implementação (notação de Chen; o GitHub renderiza o Mermaid).

```mermaid
flowchart LR
  U[USUÁRIO] ---|1| R1{faz} ---|N| RES[RESERVA]
  RES ---|N| R2{ocupa} ---|1| S[SALA]
  S ---|N| R3{"possui<br/>(quantidade)"} ---|N| REC[RECURSO]
  RES ---|1| R4{é registrada em} ---|N| L[LOG DE RESERVA]
```

| Relacionamento | Cardinalidade | Leitura |
|---|---|---|
| Usuário **faz** Reserva | 1:N | um usuário faz várias reservas; cada reserva é de um usuário |
| Reserva **ocupa** Sala | N:1 | cada reserva é de uma sala; uma sala tem várias reservas |
| Sala **possui** Recurso | N:N | uma sala tem vários recursos e um recurso (ex.: projetor) está em várias salas; o relacionamento tem o atributo *quantidade* |
| Reserva **é registrada em** Log | 1:N | cada inserção, alteração ou cancelamento da reserva gera um registro |

Atributos principais:
- **Usuário**: nome, e-mail, tipo (aluno/professor/servidor), ativo.
- **Sala**: nome, tipo (sala/laboratório/auditório), bloco, capacidade.
- **Recurso**: nome.
- **Reserva**: período (início e fim), participantes, motivo, status (ativa/cancelada), datas de criação e cancelamento.
- **Log**: operação, status antes, status depois, usuário do banco, momento.

## DER lógico

```mermaid
erDiagram
  usuario ||--o{ reserva : faz
  sala    ||--o{ reserva : ocupa
  sala    ||--o{ sala_recurso : possui
  recurso ||--o{ sala_recurso : "está em"
  reserva ||..o{ log_reserva : "auditada em (sem FK)"

  usuario {
    integer id PK
    varchar nome "NOT NULL"
    email email "DOMAIN, UNIQUE"
    tipo_usuario tipo "ENUM"
    boolean ativo
  }
  sala {
    integer id PK
    varchar nome "UNIQUE"
    tipo_sala tipo "ENUM"
    varchar bloco
    integer capacidade "CHECK > 0"
  }
  recurso {
    integer id PK
    varchar nome "UNIQUE"
  }
  sala_recurso {
    integer sala_id PK,FK
    integer recurso_id PK,FK
    integer quantidade "CHECK > 0"
  }
  reserva {
    bigint id PK
    integer sala_id FK
    integer usuario_id FK
    tstzrange periodo "EXCLUDE sem_conflito"
    integer participantes "CHECK > 0"
    varchar motivo
    status_reserva status "ENUM"
    timestamptz criada_em
    timestamptz cancelada_em
  }
  log_reserva {
    bigint id PK
    bigint reserva_id
    varchar operacao "CHECK"
    status_reserva status_anterior
    status_reserva status_novo
    name usuario_banco
    timestamptz registrado_em
  }
```

O script completo está em [sql/01_schema.sql](../sql/01_schema.sql).

## Decisões de integridade

| Restrição | Onde | Por quê |
|---|---|---|
| `EXCLUDE USING gist (sala_id WITH =, periodo WITH &&) WHERE (status = 'ATIVA')` | reserva | impede duas reservas ativas sobrepostas na mesma sala, inclusive sob concorrência. Reservas canceladas não bloqueiam o horário. Precisa da extensão `btree_gist` para usar `=` em `integer` num índice GiST. |
| `tstzrange` com limites `[início, fim)` | reserva.periodo | um único valor representa o intervalo. O fim é aberto, então 08h–10h e 10h–12h não conflitam. |
| `CHECK periodo_valido` | reserva | o período precisa ter início e fim. Um período vazio (início = fim) ou sem limite tem `lower`/`upper` nulo e é recusado. Início depois do fim já é recusado pelo próprio `tstzrange`. |
| ENUM `status_reserva`, `tipo_sala`, `tipo_usuario` | | conjuntos fechados e pequenos de valores; ocupam 4 bytes e rejeitam valores inválidos |
| DOMAIN `email` | usuario.email | regra de formato (`algo@algo.algo`, com `LIKE`) definida uma vez e reutilizável em qualquer tabela |
| `UNIQUE` | usuario.email, sala.nome, recurso.nome | chaves naturais: não pode haver dois cadastros do mesmo e-mail ou duas salas com o mesmo nome |

### ON DELETE de cada FK

| FK | Ação | Justificativa |
|---|---|---|
| reserva → usuario | `RESTRICT` | apagar o usuário apagaria ou deixaria órfão o histórico de reservas, que alimenta relatórios e auditoria. Para tirar alguém do sistema, marca-se `ativo = false`. |
| reserva → sala | `RESTRICT` | mesmo motivo: não se perde o histórico de ocupação de uma sala. |
| sala_recurso → sala | `CASCADE` | o vínculo "sala X tem projetor" não tem significado sem a sala. |
| sala_recurso → recurso | `CASCADE` | idem: se um tipo de recurso deixa de existir, os vínculos dele somem. |
| log_reserva → reserva | **sem FK** | o log é auditoria e precisa sobreviver até à exclusão da reserva. Com FK, o `DELETE` da reserva falharia (RESTRICT) ou apagaria o próprio log (CASCADE). O log também registra a operação EXCLUSAO, que só pode ser gravada se a linha de log puder apontar para um id que já não existe. |

## Justificativa da 3FN

**1FN** (valores atômicos, sem grupos repetidos): cada coluna guarda um único valor. Os recursos de uma sala não são uma lista dentro de `sala`. Eles ficam em `sala_recurso`, uma linha por par sala/recurso. `periodo` é um `tstzrange`, um valor único do PostgreSQL com operadores próprios (como `&&`, sobreposição), e não um grupo repetido. É usado como unidade em todas as regras.

**2FN** (nenhum atributo depende de parte da chave): só `sala_recurso` tem chave composta `(sala_id, recurso_id)`, e o único atributo não chave, `quantidade`, depende do par inteiro: "quantos projetores *esta sala* tem". O nome do recurso ou a capacidade da sala ficam nas tabelas deles. As demais tabelas têm chave simples, então atendem a 2FN automaticamente.

**3FN** (nenhum atributo não chave depende de outro atributo não chave):
- Em `reserva`, guardamos `sala_id` e `usuario_id`, nunca o nome ou a capacidade da sala nem o nome do usuário. Esses dados são obtidos por JOIN nas views, então mudar o nome de uma sala não exige atualizar milhares de reservas.
- A duração e o dia da reserva **não** são colunas: são calculados a partir de `periodo` (`upper - lower`, `lower::date`). Guardá-los seria uma dependência transitiva (`periodo → duração`).
- A taxa de ocupação não é armazenada em `sala`. Ela é calculada pela função `taxa_ocupacao`. A view materializada `mv_ocupacao_mensal` é um cache derivado e recalculável, fora do modelo normalizado.
- `cancelada_em` não é redundante com `status`: o status diz *se* a reserva foi cancelada e `cancelada_em` diz *quando*.
- Em `log_reserva`, `status_anterior` e `status_novo` são cópias **intencionais** do status em um momento do passado. Não é dado que precise ficar sincronizado com a reserva atual. Pelo contrário, o objetivo é guardar como ela *era*.
