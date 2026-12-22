#pragma once
typedef struct TTEngine TTEngine;
const TTEngine *tt_open(const char *dir, const char *client_id);
char *tt_call(const TTEngine *engine, const char *request);
void tt_free(char *reply);
