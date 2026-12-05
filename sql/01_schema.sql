-- 01_schema.sql — tabelas, tipos e integridade declarativa
-- Executar em um banco vazio:  psql -d reservas -f sql/01_schema.sql

CREATE EXTENSION IF NOT EXISTS btree_gist;  -- permite "sala_id WITH =" dentro de um índice GiST

-- Horário de Brasília para todas as sessões deste banco (datas da agenda e meses do relatório)
ALTER DATABASE reservas SET timezone = 'America/Sao_Paulo';
SET timezone = 'America/Sao_Paulo';

-- ENUMs: conjuntos fechados de valores
CREATE TYPE status_reserva AS ENUM ('ATIVA', 'CANCELADA');
CREATE TYPE tipo_sala      AS ENUM ('SALA', 'LABORATORIO', 'AUDITORIO');
CREATE TYPE tipo_usuario   AS ENUM ('ALUNO', 'PROFESSOR', 'SERVIDOR');

-- DOMAIN: e-mail validado em um único lugar e reutilizável
CREATE DOMAIN email AS varchar(120)
  CHECK (VALUE LIKE '%_@_%._%');

CREATE TABLE usuario (
  id     integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nome   varchar(100) NOT NULL,
  email  email        NOT NULL UNIQUE,
  tipo   tipo_usuario NOT NULL,
  ativo  boolean      NOT NULL DEFAULT true
);

CREATE TABLE sala (
  id          integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nome        varchar(60) NOT NULL UNIQUE,
  tipo        tipo_sala   NOT NULL,
  bloco       varchar(10) NOT NULL,
  capacidade  integer     NOT NULL CHECK (capacidade > 0)
);

CREATE TABLE recurso (
  id    integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nome  varchar(60) NOT NULL UNIQUE
);

-- N:N sala x recurso. CASCADE: o vínculo não tem sentido sem a sala ou o recurso.
CREATE TABLE sala_recurso (
  sala_id     integer NOT NULL REFERENCES sala(id)    ON DELETE CASCADE,
  recurso_id  integer NOT NULL REFERENCES recurso(id) ON DELETE CASCADE,
  quantidade  integer NOT NULL DEFAULT 1 CHECK (quantidade > 0),
  PRIMARY KEY (sala_id, recurso_id)
);

-- RESTRICT: não se apaga sala/usuário com histórico de reservas (desative o usuário em vez disso).
CREATE TABLE reserva (
  id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  sala_id        integer        NOT NULL REFERENCES sala(id)    ON DELETE RESTRICT,
  usuario_id     integer        NOT NULL REFERENCES usuario(id) ON DELETE RESTRICT,
  periodo        tstzrange      NOT NULL,
  participantes  integer        NOT NULL CHECK (participantes > 0),
  motivo         varchar(200)   NOT NULL,
  status         status_reserva NOT NULL DEFAULT 'ATIVA',
  criada_em      timestamptz    NOT NULL DEFAULT now(),
  cancelada_em   timestamptz,
  -- Período vazio ou sem início/fim tem limite NULL, então é recusado aqui.
  CONSTRAINT periodo_valido CHECK (lower(periodo) IS NOT NULL AND upper(periodo) IS NOT NULL),
  -- Núcleo do projeto: duas reservas ATIVAS da mesma sala não podem ter períodos que se sobrepõem.
  -- tstzrange padrão é [inicio, fim): 08:00-10:00 e 10:00-12:00 NÃO conflitam.
  CONSTRAINT sem_conflito EXCLUDE USING gist (sala_id WITH =, periodo WITH &&) WHERE (status = 'ATIVA')
);

-- Auditoria. Sem FK para reserva de propósito: o log precisa sobreviver mesmo se a reserva for apagada.
CREATE TABLE log_reserva (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  reserva_id      bigint      NOT NULL,
  operacao        varchar(12) NOT NULL CHECK (operacao IN ('INSERCAO', 'ALTERACAO', 'CANCELAMENTO', 'EXCLUSAO')),
  status_anterior status_reserva,
  status_novo     status_reserva,
  usuario_banco   name        NOT NULL DEFAULT session_user,
  registrado_em   timestamptz NOT NULL DEFAULT clock_timestamp()
);
