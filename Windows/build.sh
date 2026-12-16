#!/bin/sh
set -eu
export ZIG_GLOBAL_CACHE_DIR="$PWD/../zigcache"
export ZIG_LOCAL_CACHE_DIR="$PWD/../ziglocal"
"${ZIG:-../compiler/ziglang/zig}" cc -target x86_64-windows-gnu -O2 -s -municode -Wl,--subsystem,windows -DUNICODE -D_UNICODE main.c icon.rc -o Zaryad.exe -lbthprops -lsetupapi -lhid -lshell32 -lgdi32 -luser32 -ladvapi32
