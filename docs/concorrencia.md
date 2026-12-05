# Concorrência: dois usuários, mesmo horário

Objetivo: mostrar que duas sessões simultâneas **não** conseguem reservar a mesma sala no mesmo horário. A aplicação não verifica nada: quem impede é a constraint `sem_conflito` (`EXCLUDE USING gist (sala_id WITH =, periodo WITH &&) WHERE (status = 'ATIVA')`).

## Roteiro manual (dois terminais psql)

Abra dois terminais, os dois conectados como a role da aplicação:

```
psql -U app_reservas -d reservas
```

Troque a data por um dia futuro. Os usuários 199 e 200 não têm reservas futuras na carga.

| Passo | Sessão A | Sessão B |
|---|---|---|
| 1 | `BEGIN;` | |
| 2 | `SELECT criar_reserva(199, 1, '2027-02-03 14:00', '2027-02-03 16:00', 10, 'Aula');` → devolve o id | |
| 3 | | `BEGIN;` |
| 4 | | `SELECT criar_reserva(200, 1, '2027-02-03 15:00', '2027-02-03 17:00', 10, 'Reunião');` → **fica travada** |
| 5 | `COMMIT;` | |
| 6 | | destrava com `ERROR: A sala Sala 101 já está reservada em parte desse horário (03/02/2027 15:00 a 17:00).` |
| 7 | | `ROLLBACK;` |

Variação: no passo 5, faça `ROLLBACK;` na sessão A. A sessão B destrava e **consegue** reservar, porque a reserva de A nunca existiu.

Para ver o bloqueio enquanto B espera, rode como `postgres` em um terceiro terminal:

```sql
SELECT pid, state, wait_event_type, wait_event, left(query, 60)
FROM pg_stat_activity WHERE usename = 'app_reservas';
```

A sessão B aparece com `wait_event_type = Lock` e `wait_event = transactionid`.

## Por que funciona

1. A insere a reserva e grava a entrada no índice GiST da constraint. A transação continua aberta, então a linha ainda não está visível para os outros.
2. B tenta inserir um período que se sobrepõe (`&&`) ao de A. Ao checar a exclusão, o PostgreSQL encontra a linha de A, que ainda não foi confirmada. Ele não sabe se ela vai existir, então **espera** a transação de A terminar.
3. A dá COMMIT, a linha passa a existir e B recebe `exclusion_violation` (SQLSTATE `23P01`). A função `criar_reserva` captura esse erro e o troca pela mensagem amigável, que a aplicação só repassa.

Uma checagem do tipo "SELECT para ver se está livre e depois INSERT", feita na aplicação ou na função, **não** funcionaria. Com o isolamento padrão (READ COMMITTED), as duas sessões fariam o SELECT ao mesmo tempo, as duas veriam a sala livre e as duas inseririam. A constraint fecha essa janela porque a checagem e a gravação são uma operação só, no índice.

O limite de 3 reservas futuras por usuário tem a mesma janela de corrida, e por isso o trigger faz `SELECT ... FROM usuario WHERE id = ... FOR UPDATE` antes de contar. Duas reservas simultâneas do **mesmo** usuário ficam em fila na linha dele.

## Roteiro automático

[demo_concorrencia.py](../demo_concorrencia.py) faz o mesmo com duas conexões em threads e confere o resultado com `assert`:

```
$ python demo_concorrencia.py
[ 0.03s] A: BEGIN; SELECT criar_reserva(usuário 199, Sala 101, 14h-16h)
[ 0.05s] A: reserva #15711 inserida, transação ainda ABERTA
[ 0.20s] B: BEGIN; SELECT criar_reserva(usuário 200, Sala 101, 14h-16h) ...
[ 2.06s] A: B ainda esperando? True  -> COMMIT
[ 2.06s] B: ERRO: A sala Sala 101 já está reservada em parte desse horário (03/02/2027 14:00 a 16:00).
OK: só uma das duas reservas foi gravada.
```

B ficou parada por cerca de 2 s, exatamente o tempo que A segurou a transação, e falhou logo depois do COMMIT de A.
