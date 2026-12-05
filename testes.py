"""Confere as regras do banco usando a role da aplicação. Tudo roda numa transação
desfeita no final, então não deixa lixo. Uso: python testes.py"""
from datetime import date, timedelta

import psycopg

from app import DSN

DIA = date.today() + timedelta(days=90)
CRIAR = "SELECT criar_reserva(%s, %s, %s, %s, %s, 'teste')"


def h(hora):
    return f"{DIA} {hora}"


def falha(conn, query, params, esperado):
    """esperado: trecho da mensagem do RAISE ou classe do erro (mensagens nativas mudam com o idioma)."""
    try:
        with conn.transaction():  # savepoint: o erro não aborta a transação de teste
            conn.execute(query, params)
    except psycopg.Error as e:
        if isinstance(esperado, str):
            assert esperado in e.diag.message_primary, e.diag.message_primary
        else:
            assert isinstance(e, esperado), e
    else:
        raise AssertionError(f"deveria falhar com: {esperado}")


def criar(conn, *args):
    return conn.execute(CRIAR, args).fetchone()[0]


with psycopg.connect(DSN) as conn:
    # usuário 190 não tem reservas futuras na carga
    ids = [criar(conn, 190, 1, h("08:00"), h("10:00"), 5),
           criar(conn, 190, 2, h("08:00"), h("10:00"), 5),
           criar(conn, 190, 3, h("08:00"), h("10:00"), 5)]
    falha(conn, CRIAR, (190, 4, h("08:00"), h("10:00"), 5), "3 reservas ativas futuras")

    # sobreposição na mesma sala (EXCLUDE), mas horário encostado [10h, 12h) é permitido
    falha(conn, CRIAR, (191, 1, h("09:00"), h("11:00"), 5), "já está reservada")
    criar(conn, 191, 1, h("10:00"), h("12:00"), 5)

    falha(conn, CRIAR, (192, 5, h("08:00"), h("13:00"), 5), "máximo permitido é 4 horas")
    falha(conn, CRIAR, (192, 5, h("08:00"), h("09:00"), 999), "comporta")
    falha(conn, CRIAR, (192, 5, h("08:00"), h("09:00"), 0), "maior que zero")
    falha(conn, CRIAR, (192, 5, h("09:00"), h("08:00"), 5), "término deve ser depois")
    falha(conn, CRIAR, (192, 5, "2020-01-01 08:00", "2020-01-01 09:00", 5), "já passou")
    falha(conn, CRIAR, (9999, 5, h("08:00"), h("09:00"), 5), "não existe")

    # cancelamento: só o dono, uma vez; libera o horário e a cota do usuário
    falha(conn, "SELECT cancelar_reserva(%s, 191)", (ids[0],), "outro usuário")
    conn.execute("SELECT cancelar_reserva(%s, 190)", (ids[0],))
    falha(conn, "SELECT cancelar_reserva(%s, 190)", (ids[0],), "já está cancelada")
    criar(conn, 190, 1, h("08:00"), h("10:00"), 5)

    # a role da aplicação não enxerga as tabelas
    sem_permissao = psycopg.errors.InsufficientPrivilege
    falha(conn, "SELECT * FROM reserva", (), sem_permissao)
    falha(conn, "DELETE FROM log_reserva", (), sem_permissao)
    falha(conn, "REFRESH MATERIALIZED VIEW mv_ocupacao_mensal", (), sem_permissao)

    assert conn.execute("SELECT taxa_ocupacao(1, %s)", (DIA,)).fetchone()[0] > 0

    conn.rollback()

print("OK: todas as regras conferidas.")
