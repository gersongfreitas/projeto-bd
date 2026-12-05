-- 06_consultas.sql — 5 consultas analíticas (rodar com psql: psql -d reservas -f sql/06_consultas.sql)

-- 1) JOIN + GROUP BY + HAVING
-- Quais recursos estão nas salas mais usadas? Horas reservadas (últimos 90 dias) por recurso,
-- apenas recursos com mais de 1000 horas.
SELECT rc.nome                         AS recurso,
       count(DISTINCT s.id)            AS salas_com_recurso,
       count(*)                        AS reservas,
       round(sum(extract(epoch FROM upper(r.periodo) - lower(r.periodo))) / 3600) AS horas
FROM reserva r
JOIN sala s          ON s.id = r.sala_id
JOIN sala_recurso sr ON sr.sala_id = s.id
JOIN recurso rc      ON rc.id = sr.recurso_id
WHERE r.status = 'ATIVA'
  AND lower(r.periodo) >= current_date - 90
GROUP BY rc.nome
HAVING sum(extract(epoch FROM upper(r.periodo) - lower(r.periodo))) / 3600 > 1000
ORDER BY horas DESC;

-- 2) SUBCONSULTA
-- Usuários que cancelaram mais reservas do que a média de cancelamentos por usuário.
SELECT u.nome, u.tipo, count(*) AS cancelamentos
FROM reserva r
JOIN usuario u ON u.id = r.usuario_id
WHERE r.status = 'CANCELADA'
GROUP BY u.id, u.nome, u.tipo
HAVING count(*) > (SELECT avg(qtd)
                   FROM (SELECT count(*) AS qtd
                         FROM reserva
                         WHERE status = 'CANCELADA'
                         GROUP BY usuario_id) por_usuario)
ORDER BY cancelamentos DESC
LIMIT 10;

-- 3) CTE
-- Taxa de cancelamento por sala: o CTE conta reservas e cancelamentos, a consulta final calcula o %.
WITH totais AS (
  SELECT sala_id,
         count(*) AS reservas,
         sum(CASE WHEN status = 'CANCELADA' THEN 1 ELSE 0 END) AS canceladas
  FROM reserva
  GROUP BY sala_id
)
SELECT s.nome AS sala,
       t.reservas,
       t.canceladas,
       round(100.0 * t.canceladas / t.reservas, 1) AS pct_cancelamento
FROM totais t
JOIN sala s ON s.id = t.sala_id
ORDER BY pct_cancelamento DESC;

-- 4) WINDOW FUNCTION: RANK()
-- Top 3 salas mais ocupadas de cada mês (ranking reinicia a cada mês com PARTITION BY).
SELECT mes, posicao, sala, horas
FROM (
  SELECT mes, sala, horas,
         RANK() OVER (PARTITION BY mes ORDER BY horas DESC) AS posicao
  FROM (
    SELECT date_trunc('month', lower(r.periodo))::date AS mes,
           s.nome AS sala,
           round(sum(extract(epoch FROM upper(r.periodo) - lower(r.periodo))) / 3600, 1) AS horas
    FROM reserva r
    JOIN sala s ON s.id = r.sala_id
    WHERE r.status = 'ATIVA'
    GROUP BY 1, s.nome
  ) horas_mes
) ranking
WHERE posicao <= 3
ORDER BY mes DESC, posicao;

-- 5) WINDOW FUNCTION: LAG() e SUM() OVER
-- Evolução mensal: reservas no mês, variação em relação ao mês anterior e total acumulado.
SELECT mes,
       reservas,
       reservas - LAG(reservas) OVER (ORDER BY mes) AS variacao,
       SUM(reservas) OVER (ORDER BY mes)            AS acumulado
FROM (
  SELECT date_trunc('month', lower(periodo))::date AS mes, count(*) AS reservas
  FROM reserva
  WHERE status = 'ATIVA'
  GROUP BY 1
) por_mes
ORDER BY mes;
