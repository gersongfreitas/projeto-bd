-- 04_seguranca.sql — role da aplicação: só EXECUTE nas functions e SELECT nas views

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_reservas') THEN
    -- Senha de desenvolvimento; em produção viria de um cofre de segredos.
    CREATE ROLE app_reservas LOGIN PASSWORD 'app_reservas';
  END IF;
END $$;

-- Por padrão o PostgreSQL dá EXECUTE de toda function a PUBLIC: retiramos.
REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM PUBLIC, app_reservas;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, app_reservas;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, app_reservas;

GRANT USAGE ON SCHEMA public TO app_reservas;

-- Views executam com os privilégios do dono, então leem as tabelas por ela.
GRANT SELECT ON v_agenda_dia, v_reservas_usuario, v_salas, v_usuarios, mv_ocupacao_mensal TO app_reservas;

-- Functions SECURITY DEFINER: escrevem nas tabelas em nome da aplicação, com as validações.
GRANT EXECUTE ON FUNCTION
  criar_reserva(integer, integer, timestamptz, timestamptz, integer, text),
  cancelar_reserva(bigint, integer),
  taxa_ocupacao(integer, date),
  atualizar_ocupacao()
TO app_reservas;
