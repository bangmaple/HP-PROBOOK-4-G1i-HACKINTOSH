#!/bin/bash
# Lists crates the translator build needs that the local cargo cache lacks (read-only).
# usage: check-offline-deps.sh <repo>/translator/wrapper/Cargo.lock
awk '/^name = /{n=$3} /^version = /{v=$3; gsub(/"/,"",n); gsub(/"/,"",v); print n"-"v}' "$1" | sort -u > /tmp/need.$$
ls ~/.cargo/registry/cache/*/ | sed 's/\.crate$//' | sort -u > /tmp/have.$$
comm -23 /tmp/need.$$ /tmp/have.$$; rm -f /tmp/need.$$ /tmp/have.$$
