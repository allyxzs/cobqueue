COBC ?= cobc
CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra -Werror -std=c11
COBFLAGS ?= -free -Wall -O2
.PHONY: all test clean demo assets
all: build/cobqueue
build/schema.h: sql/schema.sql sql/migrate-v1-v2.sql scripts/embed-schema.py
	python3 scripts/embed-schema.py
build/bridge.o: src/bridge.c build/schema.h
	$(CC) $(CFLAGS) -Ibuild -c $< -o $@
build/cobqueue: src/cobqueue.cob src/handlers/sum.cob build/bridge.o
	$(COBC) $(COBFLAGS) -x $^ -lsqlite3 -o $@
test: all
	python3 -m unittest discover -s tests -v
demo: all
	bash scripts/demo.sh
assets: all
	python3 scripts/render-demo.py
clean:
	rm -rf build
