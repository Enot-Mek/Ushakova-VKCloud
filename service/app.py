import os
import socket
from contextlib import closing

import pymysql
from flask import Flask, redirect, render_template, request, url_for

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 8192
NODE = socket.gethostname()


def connect():
    return pymysql.connect(
        host=os.environ["BOARD_DB_HOST"],
        user=os.environ["BOARD_DB_USER"],
        password=os.environ["BOARD_DB_PASSWORD"],
        database=os.environ["BOARD_DB_NAME"],
        charset="utf8mb4",
        autocommit=True,
        connect_timeout=3,
        read_timeout=3,
        write_timeout=3,
    )


@app.get("/health")
def health():
    try:
        with closing(connect()) as db, db.cursor() as cursor:
            cursor.execute("SELECT id FROM entries LIMIT 1")
    except pymysql.MySQLError:
        return {"status": "unavailable", "node": NODE}, 503
    return {"status": "ok", "node": NODE}


@app.get("/")
def index():
    with closing(connect()) as db, db.cursor() as cursor:
        cursor.execute("SELECT message FROM entries ORDER BY id DESC LIMIT 20")
        messages = [row[0] for row in cursor.fetchall()]
    return render_template("index.html", messages=messages, node=NODE)


@app.post("/entries")
def add_entry():
    message = request.form.get("message", "").strip()
    if not 1 <= len(message) <= 200:
        return "Введите сообщение длиной от 1 до 200 символов.", 400
    with closing(connect()) as db, db.cursor() as cursor:
        cursor.execute("INSERT INTO entries (message) VALUES (%s)", (message,))
    return redirect(url_for("index"), code=303)


@app.errorhandler(pymysql.MySQLError)
def database_error(error):
    app.logger.warning("Database operation failed: %s", type(error).__name__)
    return "База данных временно недоступна.", 503


def init_db():
    with closing(connect()) as db, db.cursor() as cursor:
        cursor.execute("""
            CREATE TABLE IF NOT EXISTS entries (
                id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
                message VARCHAR(200) NOT NULL
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        """)


if __name__ == "__main__":
    init_db()
