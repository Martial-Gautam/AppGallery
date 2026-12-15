#!/bin/bash
# fixtures.sh <repo clone> <schema.json> — reads the key from ../.env
here=$(cd "$(dirname "$0")" && pwd); set -a; . "$here/../.env"; set +a
python3 "$here/make_fixtures.py" "$1" "$here/out" "$2" "$here/fixtures/world.json"
