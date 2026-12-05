"""Casca web do sistema de reservas. Toda regra de negócio está no PostgreSQL:
a aplicação só lê views, chama functions e repassa as mensagens de erro do banco."""
import os
from datetime import date

import psycopg
from flask import Flask, flash, redirect, render_template, request, url_for

DSN = os.environ.get("DATABASE_URL", "postgresql://app_reservas:app_reservas@localhost:5432/reservas")

app = Flask(__name__)
app.secret_key = os.environ.get("SECRET_KEY", "dev")


def sql(query, params=()):
    """Executa uma instrução em sua própria transação (autocommit) e devolve as linhas, se houver."""
    with psycopg.connect(DSN, autocommit=True) as conn:
        cur = conn.execute(query, params)
        return cur.fetchall() if cur.description else []


def erro(e):
    # Mensagem do RAISE EXCEPTION, sem o prefixo "ERROR:" e o CONTEXT do PL/pgSQL
    return e.diag.message_primary or str(e)


def salas():
    return sql("SELECT id, nome, tipo, capacidade, recursos FROM v_salas ORDER BY id")


def usuarios():
    return sql("SELECT id, nome, tipo FROM v_usuarios ORDER BY nome")


@app.get("/")
def agenda():
    sala_id = request.args.get("sala_id", "1")
    dia = request.args.get("dia", date.today().isoformat())
    linhas = []
    try:
        linhas = sql(
            "SELECT inicio, fim, usuario, participantes, motivo, reserva_id "
            "FROM v_agenda_dia WHERE sala_id = %s AND dia = %s ORDER BY inicio",
            (sala_id, dia),
        )
    except psycopg.Error as e:
        flash(erro(e), "erro")
    return render_template("agenda.html", salas=salas(), sala_id=sala_id, dia=dia, linhas=linhas)


@app.route("/reservar", methods=["GET", "POST"])
def reservar():
    f = request.form if request.method == "POST" else request.args  # GET pode vir pré-preenchido da agenda
    if request.method == "POST":
        try:
            # Valores vão como texto: quem converte e valida é o banco.
            [(reserva_id,)] = sql(
                "SELECT criar_reserva(%s, %s, %s, %s, %s, %s)",
                (f["usuario_id"], f["sala_id"], f"{f['dia']} {f['inicio']}", f"{f['dia']} {f['fim']}",
                 f["participantes"], f["motivo"]),
            )
            flash(f"Reserva #{reserva_id} criada.", "ok")
            return redirect(url_for("agenda", sala_id=f["sala_id"], dia=f["dia"]))
        except psycopg.Error as e:
            flash(erro(e), "erro")
    return render_template("reservar.html", salas=salas(), usuarios=usuarios(), f=f)


@app.get("/reservas")
def reservas():
    usuario_id = request.args.get("usuario_id")
    linhas = []
    if usuario_id:
        linhas = sql(
            "SELECT reserva_id, sala, inicio, fim, participantes, motivo, status, pode_cancelar "
            "FROM v_reservas_usuario WHERE usuario_id = %s ORDER BY inicio DESC LIMIT 50",
            (usuario_id,),
        )
    return render_template("reservas.html", usuarios=usuarios(), usuario_id=usuario_id, linhas=linhas)


@app.post("/cancelar")
def cancelar():
    f = request.form
    try:
        sql("SELECT cancelar_reserva(%s, %s)", (f["reserva_id"], f["usuario_id"]))
        flash(f"Reserva #{f['reserva_id']} cancelada.", "ok")
    except psycopg.Error as e:
        flash(erro(e), "erro")
    return redirect(url_for("reservas", usuario_id=f["usuario_id"]))


@app.get("/relatorio")
def relatorio():
    mes = request.args.get("mes", date.today().strftime("%Y-%m"))
    linhas = sql(
        "SELECT sala, qtd_reservas, horas_reservadas, taxa_ocupacao "
        "FROM mv_ocupacao_mensal WHERE mes = to_date(%s, 'YYYY-MM') ORDER BY taxa_ocupacao DESC",
        (mes,),
    )
    return render_template("relatorio.html", mes=mes, linhas=linhas)


@app.post("/relatorio/atualizar")
def atualizar_relatorio():
    sql("SELECT atualizar_ocupacao()")
    flash("Relatório recalculado.", "ok")
    return redirect(url_for("relatorio", mes=request.form["mes"]))


if __name__ == "__main__":
    app.run(debug=True)
