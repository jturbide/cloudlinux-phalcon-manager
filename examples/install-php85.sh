#!/usr/bin/env bash
set -Eeuo pipefail

# PHP 8.5 should jump straight to Phalcon 5.25.0 or a newer vetted 5.25+ release.

cl-phalcon install \
  --php php85 \
  --phalcon 5.25.0 \
  --module phalcon525 \
  --yes

cl-phalcon validate --php php85 --module phalcon525
