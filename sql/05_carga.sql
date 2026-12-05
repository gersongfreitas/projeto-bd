-- 05_carga.sql — dados para testes e demonstração (rodar em banco recém-criado: assume ids 1..N)
-- ~15 mil reservas no último ano + 40 reservas futuras. Usa generate_series e random().

SELECT setseed(0.42);  -- mesma carga a cada execução

INSERT INTO recurso (nome) VALUES
  ('Projetor'), ('Computador'), ('Quadro branco'), ('Ar-condicionado'),
  ('Lousa digital'), ('Caixa de som'), ('Microscópio'), ('Bancada de eletrônica');

-- 20 salas: 1-12 salas de aula, 13-18 laboratórios, 19-20 auditórios
INSERT INTO sala (nome, tipo, bloco, capacidade)
SELECT CASE WHEN i <= 12 THEN 'Sala ' || (100 + i)
            WHEN i <= 18 THEN 'Lab ' || (i - 12)
            ELSE 'Auditório ' || (i - 18) END,
       CASE WHEN i <= 12 THEN 'SALA' WHEN i <= 18 THEN 'LABORATORIO' ELSE 'AUDITORIO' END::tipo_sala,
       chr(65 + i % 4),
       CASE WHEN i <= 12 THEN 30 + (i % 4) * 10 WHEN i <= 18 THEN 25 ELSE 150 END
FROM generate_series(1, 20) i;

INSERT INTO sala_recurso (sala_id, recurso_id, quantidade)
SELECT s.id, r.id,
       CASE WHEN r.nome = 'Computador' THEN s.capacidade ELSE 1 END
FROM sala s CROSS JOIN recurso r
WHERE r.nome IN ('Projetor', 'Quadro branco', 'Ar-condicionado')
   OR (s.tipo = 'LABORATORIO' AND r.nome = 'Computador')
   OR (s.nome IN ('Lab 5', 'Lab 6') AND r.nome IN ('Microscópio', 'Bancada de eletrônica'))
   OR (s.tipo = 'AUDITORIO' AND r.nome IN ('Caixa de som', 'Lousa digital'));

-- 200 usuários: a cada 20, um servidor; a cada 7, um professor; o resto, alunos
INSERT INTO usuario (nome, email, tipo)
SELECT 'Usuário ' || i,
       'usuario' || i || '@universidade.edu.br',
       CASE WHEN i % 20 = 0 THEN 'SERVIDOR' WHEN i % 7 = 0 THEN 'PROFESSOR' ELSE 'ALUNO' END::tipo_usuario
FROM generate_series(1, 200) i;

-- Reservas passadas: toda sala tem 3 reservas em cada dia útil do último ano, começando às
-- 08h, 13h e 19h, com 1 ou 2 horas de duração. Como os horários nunca se cruzam, não há
-- conflito. Usuário, duração, participantes e motivo são sorteados com random().
INSERT INTO reserva (sala_id, usuario_id, periodo, participantes, motivo, criada_em)
SELECT s.id,
       1 + floor(random() * 200)::int,
       tstzrange(d + h * interval '1 hour', d + (h + 1 + floor(random() * 2)) * interval '1 hour'),
       1 + floor(random() * s.capacidade)::int,
       (ARRAY['Aula','Monitoria','Reunião','Prova','Grupo de estudo','Palestra','Defesa de TCC'])[1 + floor(random() * 7)::int],
       d - interval '7 days'
FROM sala s,
     generate_series(current_date - 365, current_date - 1, interval '1 day') d,
     unnest(ARRAY[8, 13, 19]) h
WHERE extract(isodow FROM d) < 6;  -- 1 = segunda ... 5 = sexta

-- ~8% das reservas passadas foram canceladas (gera registros CANCELAMENTO no log)
UPDATE reserva
SET status = 'CANCELADA', cancelada_em = lower(periodo) - interval '1 day'
WHERE random() < 0.08;

-- 40 reservas futuras pela própria function (passam por todas as validações)
SELECT criar_reserva(
         i,
         1 + (i - 1) % 20,
         current_date + 1 + (i - 1) / 20 + interval '8 hours',   -- 20 salas por dia, 2 dias
         current_date + 1 + (i - 1) / 20 + interval '10 hours',
         10,
         'Aula agendada')
FROM generate_series(1, 40) i;

ANALYZE;
SELECT atualizar_ocupacao();
