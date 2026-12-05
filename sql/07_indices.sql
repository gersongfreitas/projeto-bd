-- 07_indices.sql — EXPLAIN ANALYZE antes e depois de 2 índices
-- Rodar com psql após a carga: psql -d reservas -f sql/07_indices.sql
-- Pode ser repetido: começa removendo os índices para medir o "antes".

DROP INDEX IF EXISTS idx_reserva_usuario;
DROP INDEX IF EXISTS idx_log_reserva_reserva;
ANALYZE reserva, log_reserva;

-- Consulta A: "minhas reservas" (tela da aplicação e contagem do trigger de limite por usuário)
\echo '=== A) ANTES: reservas de um usuário ==='
EXPLAIN ANALYZE
SELECT * FROM v_reservas_usuario WHERE usuario_id = 42 ORDER BY inicio DESC;

-- Consulta B: histórico de auditoria de uma reserva
\echo '=== B) ANTES: log de uma reserva ==='
EXPLAIN ANALYZE
SELECT * FROM log_reserva WHERE reserva_id = 5000 ORDER BY registrado_em;

-- Índice 1: reservas por usuário. O EXCLUDE já criou um índice GiST (sala_id, periodo),
-- que não ajuda quando o filtro é usuario_id.
CREATE INDEX idx_reserva_usuario ON reserva (usuario_id);

-- Índice 2: log por reserva (log_reserva não tem FK, então nada foi indexado automaticamente).
CREATE INDEX idx_log_reserva_reserva ON log_reserva (reserva_id);

ANALYZE reserva, log_reserva;

\echo '=== A) DEPOIS: reservas de um usuário ==='
EXPLAIN ANALYZE
SELECT * FROM v_reservas_usuario WHERE usuario_id = 42 ORDER BY inicio DESC;

\echo '=== B) DEPOIS: log de uma reserva ==='
EXPLAIN ANALYZE
SELECT * FROM log_reserva WHERE reserva_id = 5000 ORDER BY registrado_em;
