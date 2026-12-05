"""Duas sessões simultâneas tentam reservar a mesma sala no mesmo horário.

A sessão A reserva e segura a transação aberta. A sessão B tenta o mesmo horário
e fica BLOQUEADA no índice da constraint sem_conflito, esperando A terminar.
Quando A faz COMMIT, B recebe o erro de conflito. Nenhuma checagem é feita aqui.

Uso: python demo_concorrencia.py   (DATABASE_URL igual ao da aplicação)
"""
import threading
import time
from datetime import date, timedelta

import psycopg

from app import DSN

dia = date.today() + timedelta(days=60)
args = (1, f"{dia} 14:00", f"{dia} 16:00", 10, "Demo concorrência")
t0 = time.monotonic()


def log(sessao, msg):
    print(f"[{time.monotonic() - t0:5.2f}s] {sessao}: {msg}", flush=True)


def sessao_b(resultado):
    with psycopg.connect(DSN) as conn:
        log("B", "BEGIN; SELECT criar_reserva(usuário 200, Sala 101, 14h-16h) ...")
        try:
            conn.execute("SELECT criar_reserva(200, %s, %s, %s, %s, %s)", args)
            conn.commit()
            resultado.append("B reservou (NÃO deveria acontecer)")
        except psycopg.Error as e:
            log("B", f"ERRO: {e.diag.message_primary}")
            resultado.append("B bloqueada pelo banco")


with psycopg.connect(DSN) as a:
    log("A", "BEGIN; SELECT criar_reserva(usuário 199, Sala 101, 14h-16h)")
    [(reserva_id,)] = a.execute("SELECT criar_reserva(199, %s, %s, %s, %s, %s)", args).fetchall()
    log("A", f"reserva #{reserva_id} inserida, transação ainda ABERTA")

    resultado = []
    b = threading.Thread(target=sessao_b, args=(resultado,))
    b.start()
    time.sleep(2)
    log("A", f"B ainda esperando? {b.is_alive()}  -> COMMIT")
    a.commit()
    b.join()

    a.execute("SELECT cancelar_reserva(%s, 199)", (reserva_id,))  # limpa para poder rodar de novo
    a.commit()

assert resultado == ["B bloqueada pelo banco"], resultado
print("OK: só uma das duas reservas foi gravada.")
