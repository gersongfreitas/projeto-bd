# Índices: EXPLAIN ANALYZE antes e depois

Script: [sql/07_indices.sql](../sql/07_indices.sql). Base com 15.701 reservas e 16.936 registros de log.
Saída completa do `psql` abaixo; para os prints, rode o script no `psql` e capture a tela.

## Índice 1: `idx_reserva_usuario` em `reserva (usuario_id)`

Consulta: `SELECT * FROM v_reservas_usuario WHERE usuario_id = 42 ORDER BY inicio DESC;`

Ela é usada na tela "Minhas reservas" e o mesmo filtro aparece no trigger que conta as reservas ativas futuras do usuário em todo INSERT.

| | Plano em `reserva` | Linhas lidas e descartadas | Custo estimado | Tempo de execução |
|---|---|---|---|---|
| Antes | `Seq Scan`, `Filter: usuario_id = 42` | 15.620 | 429 | 2,498 ms |
| Depois | `Bitmap Index Scan` em `idx_reserva_usuario` + `Bitmap Heap Scan` | 0 | 178 | 0,280 ms |

Antes, o PostgreSQL lia a tabela inteira para aproveitar 81 linhas (0,5%). O índice GiST que o `EXCLUDE` cria, em `(sala_id, periodo)`, não ajuda porque o filtro é por `usuario_id`.
Com o índice, ele lê só as 81 entradas. Ele escolheu *Bitmap* e não *Index Scan* porque as 81 linhas estão espalhadas por 66 páginas: o bitmap ordena as páginas e lê cada uma uma única vez.
O ganho cresce com a tabela. A varredura sequencial é O(n), enquanto a busca no índice é O(log n) mais as linhas retornadas.

<details><summary>Planos completos</summary>

```
=== ANTES ===
 Sort  (cost=429.06..429.26 rows=81 width=66) (actual time=2.363..2.370 rows=81 loops=1)
   Sort Key: (lower(r.periodo)) DESC
   ->  Hash Join  (cost=1.45..426.49 rows=81 width=66) (actual time=0.187..2.289 rows=81 loops=1)
         Hash Cond: (r.sala_id = s.id)
         ->  Nested Loop  (cost=0.00..423.57 rows=81 width=67) (actual time=0.104..2.138 rows=81 loops=1)
               ->  Seq Scan on usuario u  (cost=0.00..5.50 rows=1 width=16) (actual time=0.036..0.057 rows=1 loops=1)
                     Filter: (id = 42)
               ->  Seq Scan on reserva r  (cost=0.00..417.26 rows=81 width=55) (actual time=0.062..2.048 rows=81 loops=1)
                     Filter: (usuario_id = 42)
                     Rows Removed by Filter: 15620
         ->  Hash  ->  Seq Scan on sala s
 Planning Time: 1.870 ms
 Execution Time: 2.498 ms

=== DEPOIS ===
 Sort  (cost=178.06..178.26 rows=81 width=66) (actual time=0.233..0.238 rows=81 loops=1)
   Sort Key: (lower(r.periodo)) DESC
   ->  Hash Join  (cost=6.36..175.49 rows=81 width=66) (actual time=0.093..0.202 rows=81 loops=1)
         Hash Cond: (r.sala_id = s.id)
         ->  Nested Loop  (cost=4.91..172.57 rows=81 width=67) (actual time=0.062..0.145 rows=81 loops=1)
               ->  Seq Scan on usuario u  (cost=0.00..5.50 rows=1 width=16) (actual time=0.008..0.019 rows=1 loops=1)
                     Filter: (id = 42)
               ->  Bitmap Heap Scan on reserva r  (cost=4.91..166.26 rows=81 width=55) (actual time=0.053..0.112 rows=81 loops=1)
                     Recheck Cond: (usuario_id = 42)
                     Heap Blocks: exact=66
                     ->  Bitmap Index Scan on idx_reserva_usuario  (cost=0.00..4.89 rows=81 width=0) (actual time=0.035..0.035 rows=81 loops=1)
                           Index Cond: (usuario_id = 42)
         ->  Hash  ->  Seq Scan on sala s
 Planning Time: 0.341 ms
 Execution Time: 0.280 ms
```
</details>

## Índice 2: `idx_log_reserva_reserva` em `log_reserva (reserva_id)`

Consulta: `SELECT * FROM log_reserva WHERE reserva_id = 5000 ORDER BY registrado_em;`

| | Plano | Linhas lidas e descartadas | Custo estimado | Tempo de execução |
|---|---|---|---|---|
| Antes | `Seq Scan`, `Filter: reserva_id = 5000` | 16.935 | 491 | 3,344 ms |
| Depois | `Index Scan using idx_log_reserva_reserva` | 0 | 8 | 0,064 ms |

A tabela de log não tem FK para `reserva`, de propósito, para o log sobreviver à exclusão da reserva. Por isso nada foi indexado automaticamente. O PostgreSQL também não indexa FKs sozinho, só PK e UNIQUE.
Aqui a consulta devolve 1 linha, então o planejador usa *Index Scan* direto. O custo estimado cai de 491 para 8 (≈60×) e o tempo cai ≈50×.
O log só cresce (cada reserva gera 1 ou mais linhas), então esse é o índice com mais impacto a longo prazo.

<details><summary>Planos completos</summary>

```
=== ANTES ===
 Sort  (cost=490.71..490.72 rows=1 width=105) (actual time=3.324..3.325 rows=1 loops=1)
   Sort Key: registrado_em
   ->  Seq Scan on log_reserva  (cost=0.00..490.70 rows=1 width=105) (actual time=0.356..3.318 rows=1 loops=1)
         Filter: (reserva_id = 5000)
         Rows Removed by Filter: 16935
 Planning Time: 0.336 ms
 Execution Time: 3.344 ms

=== DEPOIS ===
 Sort  (cost=8.31..8.32 rows=1 width=105) (actual time=0.048..0.049 rows=1 loops=1)
   Sort Key: registrado_em
   ->  Index Scan using idx_log_reserva_reserva on log_reserva  (cost=0.29..8.30 rows=1 width=105) (actual time=0.041..0.041 rows=1 loops=1)
         Index Cond: (reserva_id = 5000)
 Planning Time: 0.166 ms
 Execution Time: 0.064 ms
```
</details>

## Observações

- Os tempos variam um pouco a cada execução por causa do cache. O que importa é a mudança de plano (`Seq Scan` para índice) e a queda em "Rows Removed by Filter" e no custo.
- Índice não é de graça: cada INSERT/UPDATE em `reserva` e `log_reserva` passa a atualizar mais uma estrutura. Aqui vale a pena porque as leituras por usuário e por reserva são frequentes.
