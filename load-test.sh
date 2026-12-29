#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
exec go run ./load-test.go "$@"
