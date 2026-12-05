-- 03_views.sql — tudo o que a aplicação lê passa por aqui

-- Agenda: reservas ativas de cada sala, uma linha por reserva, com o dia separado para filtrar.
CREATE VIEW v_agenda_dia AS
SELECT r.id                      AS reserva_id,
       s.id                      AS sala_id,
       s.nome                    AS sala,
       lower(r.periodo)::date    AS dia,
       lower(r.periodo)::time    AS inicio,
       upper(r.periodo)::time    AS fim,
       u.nome                    AS usuario,
       r.participantes,
       r.motivo
FROM reserva r
JOIN sala    s ON s.id = r.sala_id
JOIN usuario u ON u.id = r.usuario_id
WHERE r.status = 'ATIVA';

-- Reservas de cada usuário (ativas e canceladas), com a indicação se ainda dá para cancelar.
CREATE VIEW v_reservas_usuario AS
SELECT r.id                AS reserva_id,
       u.id                AS usuario_id,
       u.nome              AS usuario,
       s.nome              AS sala,
       lower(r.periodo)    AS inicio,
       upper(r.periodo)    AS fim,
       r.participantes,
       r.motivo,
       r.status,
       (r.status = 'ATIVA' AND lower(r.periodo) > now()) AS pode_cancelar
FROM reserva r
JOIN usuario u ON u.id = r.usuario_id
JOIN sala    s ON s.id = r.sala_id;

-- Catálogo de salas com seus recursos (para a tela de reserva).
CREATE VIEW v_salas AS
SELECT s.id, s.nome, s.tipo, s.bloco, s.capacidade,
       string_agg(rc.nome, ', ') AS recursos
FROM sala s
LEFT JOIN sala_recurso sr ON sr.sala_id = s.id
LEFT JOIN recurso rc      ON rc.id = sr.recurso_id
GROUP BY s.id;

-- Usuários ativos, sem e-mail (a aplicação não precisa dele).
CREATE VIEW v_usuarios AS
SELECT id, nome, tipo FROM usuario WHERE ativo;

-- Ocupação mensal por sala. Materializada porque agrega o histórico inteiro:
-- o relatório lê o resultado pronto e ele é recalculado sob demanda por atualizar_ocupacao(),
-- que é SECURITY DEFINER porque só o dono da view pode dar REFRESH.
CREATE MATERIALIZED VIEW mv_ocupacao_mensal AS
SELECT s.id                                    AS sala_id,
       s.nome                                  AS sala,
       date_trunc('month', lower(r.periodo))::date AS mes,
       count(*)                                AS qtd_reservas,
       round(sum(extract(epoch FROM upper(r.periodo) - lower(r.periodo))) / 3600, 1) AS horas_reservadas,
       taxa_ocupacao(s.id, date_trunc('month', lower(r.periodo))::date) AS taxa_ocupacao
FROM reserva r
JOIN sala s ON s.id = r.sala_id
WHERE r.status = 'ATIVA'
GROUP BY s.id, s.nome, date_trunc('month', lower(r.periodo));

CREATE FUNCTION atualizar_ocupacao() RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$ REFRESH MATERIALIZED VIEW mv_ocupacao_mensal $$;
