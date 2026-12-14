/* Narrow SQLite/POSIX adapter. Scheduling and worker policy live in COBOL. */
#define _POSIX_C_SOURCE 200809L
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <signal.h>
#include <time.h>
#include <errno.h>
#include <stdlib.h>
#include "schema.h"
static sqlite3 *db;
static sqlite3_stmt *stmt;
static volatile sig_atomic_t stopping;
static void on_signal(int sig) { (void)sig; stopping = 1; }
static int check(int rc) {
    if (rc != SQLITE_OK && rc != SQLITE_ROW && rc != SQLITE_DONE)
        fprintf(stderr, "SQLite (%d): %s\n", rc, db ? sqlite3_errmsg(db) : "open failed");
    return rc;
}
int cq_open(const char *path) {
    int rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL);
    if (rc) return check(rc);
    sqlite3_busy_timeout(db, 10000);
    struct sigaction sa = {0};
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, NULL); sigaction(SIGTERM, &sa, NULL);
    setvbuf(stdout, NULL, _IOLBF, 0);
    return check(sqlite3_exec(db, "PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL;"
                             "PRAGMA synchronous=FULL;", NULL, NULL, NULL));
}
int cq_exec(const char *sql) { return check(sqlite3_exec(db, sql, NULL, NULL, NULL)); }
int cq_schema(void) { return cq_exec(schema_sql); }
int cq_migrate(void) { return cq_exec(migrate_v1_v2_sql); }
int cq_prepare(const char *sql) {
    sqlite3_finalize(stmt); stmt = NULL;
    return check(sqlite3_prepare_v2(db, sql, -1, &stmt, NULL));
}
int cq_text(const char *key, const char *value) {
    int i = sqlite3_bind_parameter_index(stmt, key);
    return i ? check(sqlite3_bind_text(stmt, i, value, -1, SQLITE_TRANSIENT)) : 0;
}
int cq_int(const char *key, const int64_t *value) {
    int i = sqlite3_bind_parameter_index(stmt, key);
    return i ? check(sqlite3_bind_int64(stmt, i, *value)) : 0;
}
int cq_step(void) { return check(sqlite3_step(stmt)); }
int cq_finish(void) { int rc = sqlite3_finalize(stmt); stmt = NULL; return check(rc); }
int cq_number(int column, int64_t *value) { *value = sqlite3_column_int64(stmt, column); return 0; }
int cq_string(int column, char *dest, int length) {
    memset(dest, ' ', (size_t)length);
    const unsigned char *s = sqlite3_column_text(stmt, column);
    int n = sqlite3_column_bytes(stmt, column);
    if (s) memcpy(dest, s, (size_t)(n < length ? n : length));
    return 0;
}
int cq_changes(void) { return sqlite3_changes(db); }
int cq_dump(void) {
    int rc, cols = sqlite3_column_count(stmt);
    for (int i = 0; i < cols; ++i) printf("%s%s", i ? " | " : "", sqlite3_column_name(stmt,i));
    putchar('\n');
    while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
        for (int i = 0; i < cols; ++i) {
            const unsigned char *s = sqlite3_column_text(stmt,i);
            printf("%s%s", i ? " | " : "", s ? (const char *)s : "-");
        }
        putchar('\n');
    }
    return rc == SQLITE_DONE ? 0 : check(rc);
}
static void json_string(const unsigned char *s) {
    putchar('"');
    for (; s && *s; ++s) {
        unsigned char c = *s;
        if (c == '"' || c == '\\') printf("\\%c", c);
        else if (c == '\n') fputs("\\n", stdout);
        else if (c == '\r') fputs("\\r", stdout);
        else if (c == '\t') fputs("\\t", stdout);
        else if (c < 0x20) printf("\\u%04x", c);
        else putchar(c); /* UTF-8 bytes pass through unchanged. */
    }
    putchar('"');
}
int cq_dump_json(void) {
    int rc, cols = sqlite3_column_count(stmt), first_row = 1;
    putchar('[');
    while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
        printf("%s{", first_row ? "" : ",");
        first_row = 0;
        for (int i = 0; i < cols; ++i) {
            if (i) putchar(',');
            json_string((const unsigned char *)sqlite3_column_name(stmt, i));
            putchar(':');
            int type = sqlite3_column_type(stmt, i);
            const unsigned char *text = sqlite3_column_text(stmt, i);
            if (type == SQLITE_NULL || !text) fputs("null", stdout);
            else if (type == SQLITE_INTEGER || type == SQLITE_FLOAT)
                fputs((const char *)text, stdout);
            else json_string(text);
        }
        putchar('}');
    }
    puts("]");
    return rc == SQLITE_DONE ? 0 : check(rc);
}
int cq_pause(int milliseconds) {
    struct timespec delay = { milliseconds / 1000, (milliseconds % 1000) * 1000000L };
    while (!stopping && nanosleep(&delay, &delay) && errno == EINTR) {}
    return stopping;
}
int cq_stopped(void) { return stopping; }
int cq_close(void) {
    sqlite3_finalize(stmt); stmt = NULL;
    int rc = sqlite3_close(db); db = NULL; return rc;
}
