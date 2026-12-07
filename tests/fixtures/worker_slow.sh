#!/bin/sh
set -eu
[ -f hello.txt ] || exit 1
exec sleep 2
