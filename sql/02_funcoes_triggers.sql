-- 02_funcoes_triggers.sql — regras de negócio, auditoria e funções chamadas pela aplicação

-- ---------------------------------------------------------------------------
-- Trigger (a): auditoria. Grava em log_reserva toda inserção, alteração,
-- cancelamento e exclusão de reserva, com o status antes e depois.
-- ---------------------------------------------------------------------------
CREATE FUNCTION fn_auditar_reserva() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_operacao text;
BEGIN
  v_operacao := CASE
    WHEN TG_OP = 'INSERT' THEN 'INSERCAO'
    WHEN TG_OP = 'DELETE' THEN 'EXCLUSAO'
    WHEN OLD.status = 'ATIVA' AND NEW.status = 'CANCELADA' THEN 'CANCELAMENTO'
    ELSE 'ALTERACAO'
  END;

  -- No INSERT o OLD é nulo; no DELETE o NEW é nulo.
  INSERT INTO log_reserva (reserva_id, operacao, status_anterior, status_novo)
  VALUES (COALESCE(NEW.id, OLD.id), v_operacao, OLD.status, NEW.status);
  RETURN NULL;  -- AFTER trigger: valor de retorno é ignorado
END $$;

CREATE TRIGGER trg_auditar_reserva
AFTER INSERT OR UPDATE OR DELETE ON reserva
FOR EACH ROW EXECUTE FUNCTION fn_auditar_reserva();

-- ---------------------------------------------------------------------------
-- Trigger (b): regras de negócio, valem para QUALQUER escrita na tabela
-- (aplicação, psql, carga), não só para quem chama criar_reserva.
--   1. duração máxima de 4 horas
--   2. participantes não podem exceder a capacidade da sala
--   3. no máximo 3 reservas ATIVAS futuras por usuário
-- ---------------------------------------------------------------------------
CREATE FUNCTION fn_regras_reserva() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_capacidade integer;
  v_nome_sala  text;
  v_futuras    integer;
BEGIN
  IF NEW.status <> 'ATIVA' THEN
    RETURN NEW;  -- cancelar nunca é bloqueado por estas regras
  END IF;

  IF upper(NEW.periodo) - lower(NEW.periodo) > interval '4 hours' THEN
    RAISE EXCEPTION 'A reserva dura % e o máximo permitido é 4 horas.',
      upper(NEW.periodo) - lower(NEW.periodo);
  END IF;

  SELECT capacidade, nome INTO v_capacidade, v_nome_sala FROM sala WHERE id = NEW.sala_id;
  IF NEW.participantes > v_capacidade THEN
    RAISE EXCEPTION 'A sala % comporta % pessoas, mas a reserva tem % participantes.',
      v_nome_sala, v_capacidade, NEW.participantes;
  END IF;

  IF upper(NEW.periodo) > now() THEN
    -- Trava a linha do usuário: duas transações simultâneas do mesmo usuário
    -- não conseguem contar "2" ao mesmo tempo e ambas inserirem a 4ª reserva.
    PERFORM 1 FROM usuario WHERE id = NEW.usuario_id FOR UPDATE;

    SELECT count(*) INTO v_futuras
    FROM reserva
    WHERE usuario_id = NEW.usuario_id
      AND status = 'ATIVA'
      AND upper(periodo) > now()
      AND id <> NEW.id;

    IF v_futuras >= 3 THEN
      RAISE EXCEPTION 'O usuário já possui 3 reservas ativas futuras, que é o limite. Cancele uma antes de reservar outra.';
    END IF;
  END IF;

  RETURN NEW;
END $$;

CREATE TRIGGER trg_regras_reserva
BEFORE INSERT OR UPDATE OF sala_id, usuario_id, periodo, participantes, status ON reserva
FOR EACH ROW EXECUTE FUNCTION fn_regras_reserva();

-- ---------------------------------------------------------------------------
-- criar_reserva: valida os dados e insere. Roda inteira na transação de quem
-- chama: ou tudo é gravado (reserva + log), ou nada.
-- SECURITY DEFINER: executa com os privilégios do dono, por isso a role da
-- aplicação consegue reservar sem ter INSERT na tabela.
-- ---------------------------------------------------------------------------
CREATE FUNCTION criar_reserva(
  p_usuario_id    integer,
  p_sala_id       integer,
  p_inicio        timestamptz,
  p_fim           timestamptz,
  p_participantes integer,
  p_motivo        text
) RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id        bigint;
  v_nome_sala text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM usuario WHERE id = p_usuario_id AND ativo) THEN
    RAISE EXCEPTION 'Usuário % não existe ou está inativo.', p_usuario_id;
  END IF;

  SELECT nome INTO v_nome_sala FROM sala WHERE id = p_sala_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sala % não existe.', p_sala_id;
  END IF;

  IF p_inicio IS NULL OR p_fim IS NULL OR p_fim <= p_inicio THEN
    RAISE EXCEPTION 'O horário de término deve ser depois do horário de início.';
  END IF;

  IF p_inicio <= now() THEN
    RAISE EXCEPTION 'Não é possível reservar um horário que já passou.';
  END IF;

  IF coalesce(trim(p_motivo), '') = '' THEN
    RAISE EXCEPTION 'Informe o motivo da reserva.';
  END IF;

  BEGIN
    INSERT INTO reserva (sala_id, usuario_id, periodo, participantes, motivo)
    VALUES (p_sala_id, p_usuario_id, tstzrange(p_inicio, p_fim), p_participantes, trim(p_motivo))
    RETURNING id INTO v_id;
  EXCEPTION
    WHEN exclusion_violation THEN  -- disparado pela constraint sem_conflito
      RAISE EXCEPTION 'A sala % já está reservada em parte desse horário (% a %).',
        v_nome_sala, to_char(p_inicio, 'DD/MM/YYYY HH24:MI'), to_char(p_fim, 'HH24:MI');
    WHEN check_violation THEN      -- participantes <= 0
      RAISE EXCEPTION 'O número de participantes deve ser maior que zero.';
  END;

  RETURN v_id;
END $$;

-- ---------------------------------------------------------------------------
-- cancelar_reserva: só o próprio usuário, só reservas ativas que não começaram.
-- O cancelamento é lógico (status), preservando o histórico.
-- ---------------------------------------------------------------------------
CREATE FUNCTION cancelar_reserva(p_reserva_id bigint, p_usuario_id integer) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r reserva%ROWTYPE;
BEGIN
  SELECT * INTO r FROM reserva WHERE id = p_reserva_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reserva % não existe.', p_reserva_id;
  END IF;
  IF r.usuario_id <> p_usuario_id THEN
    RAISE EXCEPTION 'A reserva % pertence a outro usuário.', p_reserva_id;
  END IF;
  IF r.status = 'CANCELADA' THEN
    RAISE EXCEPTION 'A reserva % já está cancelada.', p_reserva_id;
  END IF;
  IF lower(r.periodo) <= now() THEN
    RAISE EXCEPTION 'A reserva % já começou ou já terminou e não pode ser cancelada.', p_reserva_id;
  END IF;

  UPDATE reserva SET status = 'CANCELADA', cancelada_em = now() WHERE id = p_reserva_id;
END $$;

-- ---------------------------------------------------------------------------
-- taxa_ocupacao: % das horas de funcionamento do mês (08h-22h = 14h por dia)
-- em que a sala esteve reservada. Conta as reservas ativas que começam no mês.
-- ---------------------------------------------------------------------------
CREATE FUNCTION taxa_ocupacao(p_sala_id integer, p_mes date) RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_inicio date := date_trunc('month', p_mes);
  v_fim    date := v_inicio + interval '1 month';
  v_horas  numeric;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM sala WHERE id = p_sala_id) THEN
    RAISE EXCEPTION 'Sala % não existe.', p_sala_id;
  END IF;

  SELECT coalesce(sum(extract(epoch FROM upper(periodo) - lower(periodo)) / 3600), 0)
    INTO v_horas
  FROM reserva
  WHERE sala_id = p_sala_id
    AND status = 'ATIVA'
    AND lower(periodo) >= v_inicio
    AND lower(periodo) <  v_fim;

  RETURN round(100 * v_horas / ((v_fim - v_inicio) * 14), 2);  -- v_fim - v_inicio = dias do mês
END $$;
