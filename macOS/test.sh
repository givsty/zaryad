#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
Tools/compiler.sh -target "$(uname -m)-apple-macos13.0" Sources/{Device,Polling,Hardware,MacReports,Radio,Monitor}.swift Tests/Checks.swift -o .build/Checks
.build/Checks
