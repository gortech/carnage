#!/bin/sh
# Checks the last commit as another project gets it: from Git, with the setup that the README shows.
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
rev=$(git -C "$repo" rev-parse HEAD)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM

# Without a workspace, Blood would use the default version of this computer.
BLOOD_TOOLCHAIN=$(sed -n 's/.*toolchain: "\(.*\)".*/\1/p' "$repo/workspace.blood")
export BLOOD_TOOLCHAIN BLOOD_PKG_ALLOW_LOCAL=1

# The first block of code in the README is package.blood, and the second is main.blood.
block() { awk -v n="$1" '/^```rust$/ { i++; next } /^```$/ { if (i == n) exit; next } i == n' "$repo/README.md"; }
here() { sed "s|url: \"https://github.com/gortech/carnage\", branch: \"main\"|url: \"file://$repo\", rev: \"$rev\"|"; }

mkdir "$work/hello" "$work/pure"
block 1 | here >"$work/hello/package.blood"
test "$(grep -c "rev: \"$rev\"" "$work/hello/package.blood")" -eq 2
block 2 >"$work/hello/main.blood"
cd "$work/hello"
blood pkg lock
blood build --symbols -o hello
test "$(./hello)" = "Hello from Blood"
nm hello | grep -q anomaly_awslc_

# The same without AWS-LC, and so with an older kind of key.
block 1 | here | grep -v 'carnage.awslc' >"$work/pure/package.blood"
block 2 | sed 's/carnage.awslc.Sys, carnage.awslc.Live/carnage.Unaudited/; s/new_post_quantum/new_x25519/' >"$work/pure/main.blood"
cd "$work/pure"
blood pkg lock
blood build --symbols -o pure
test "$(./pure)" = "Hello from Blood"
if nm pure | grep -q anomaly_awslc_; then echo "AWS-LC is in a program that did not ask for it" >&2; exit 1; fi

# The example and the original age open each other's files.
cd "$repo"
blood build file.main -o "$work/file"
cd "$work"
age-keygen -o key.txt 2>/dev/null
public=$(age-keygen -y key.txt)
head -c 300000 /dev/urandom >plain
./file encrypt "$public" plain ours.age
age -d -i key.txt ours.age | cmp - plain
age -r "$public" -o theirs.age plain
./file decrypt key.txt theirs.age copy
cmp copy plain
head -c 200000 theirs.age >cut.age
if ./file decrypt key.txt cut.age cut 2>/dev/null; then echo "a file that is cut off was opened" >&2; exit 1; fi
test ! -e cut
test ! -e cut.part
echo "ok"
