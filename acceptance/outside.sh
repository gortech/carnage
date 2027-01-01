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
./file decrypt key.txt theirs.age copy </dev/null
cmp copy plain
head -c 200000 theirs.age >cut.age
if ./file decrypt key.txt cut.age cut 2>/dev/null; then echo "a file that is cut off was opened" >&2; exit 1; fi
test ! -e cut
test ! -e cut.part
echo mine >cut.part
if ./file decrypt key.txt theirs.age cut 2>/dev/null; then echo "a file of somebody else was replaced" >&2; exit 1; fi
test "$(sed -n 1p cut.part)" = mine

# A limit on the size of a file, far below that of this one, stands for a full disk.
echo mine >full
if (trap '' XFSZ && ulimit -f 100 && ./file encrypt "$public" plain full 2>said); then echo "a full disk was not noticed" >&2; exit 1; fi
grep -q 'File too large' said
test "$(sed -n 1p full)" = mine
test ! -e full.part

# A file with a passphrase needs no key file. The second of these lines is the right one.
locked() { AGE_PASSPHRASE=right AGE_PASSPHRASE_WORK_FACTOR=$1 age -e -j batchpass -o "locked$1.age" plain; }
locked 10
locked 19
printf 'wrong\nright' | ./file decrypt no-such-file locked10.age opened 2>/dev/null
cmp opened plain
refused() { if ./file decrypt no-such-file "$1" refused 2>said; then echo "$1 was opened" >&2; exit 1; fi; test ! -e refused; test ! -e refused.part; }
printf 'wrong\nwrong\nwrong\nright\n' | refused locked10.age
grep -q NoMatch said
printf 'wrong\n' | refused locked10.age
grep -q stdin said
# Nobody is asked for a passphrase that could not open the file anyway.
refused locked19.age </dev/null
grep -q WorkFactor said
# The rest of a passphrase that is too long must not be the next try.
printf '%01025d\n' 1 | refused locked10.age
grep -q Invalid said

# An encryptor that could be cloned would use the same nonces twice.
cat >"$work/pure/main.blood" <<'BLOOD'
namespace hello

fn main() fails { carnage.Error } {
    provide { std.sys.Host, carnage.Unaudited } {
        let out = std.bytes.Bytes.new()
        let first = carnage.Encryptor.start([carnage.Identity.new_x25519()?.recipient()?], .Binary, mut out)?
        let second = first.clone()
        carnage.Encryptor.cancel(move first)
        carnage.Encryptor.cancel(move second)
    }
}
BLOOD
cd "$work/pure"
if blood check >said 2>&1; then echo "an encryptor can be cloned" >&2; exit 1; fi
grep -q not_copyable said

# This program compiles, but without any one of the numbered lines it forgets to end a file.
cat >ends <<'BLOOD'
namespace hello

fn look(file: [u8]) needs { carnage.Crypto } {
    let d = carnage.Decryptor.start_without_keys()
    let _ = try d.push(file, mut std.bytes.Bytes.new())
    carnage.Decryptor.cancel(move d) // 1
}

fn open(file: [u8], key: carnage.Identity) -> Vec<u8> needs { carnage.Crypto } fails { carnage.Error } {
    let out = std.bytes.Bytes.new()
    let d = carnage.Decryptor.start([key.clone()])
    {
        errdefer carnage.Decryptor.cancel(move d) // 2
        for byte in file { d.push([byte], mut out)? }
    }
    carnage.Decryptor.finish(move d, mut out)?
    out.into_vec()
}

fn begin(key: carnage.Identity) needs { std.sys.Random, carnage.Crypto } fails { carnage.Error } {
    let e = carnage.Encryptor.start([key.recipient()?], .Binary, mut std.bytes.Bytes.new())?
    carnage.Encryptor.cancel(move e) // 3
}

fn close(key: carnage.Identity) -> Vec<u8> needs { std.sys.Random, carnage.Crypto } fails { carnage.Error } {
    let out = std.bytes.Bytes.new()
    let e = carnage.Encryptor.start([key.recipient()?], .Binary, mut out)?
    {
        errdefer carnage.Encryptor.cancel(move e) // 4
        for byte in b"hello" { e.push([byte], mut out)? }
    }
    carnage.Encryptor.finish(move e, mut out)?
    out.into_vec()
}

fn main() fails { carnage.Error } {
    provide { std.sys.Host, carnage.Unaudited } {
        let key = carnage.Identity.new_x25519()?
        begin(key)?
        let file = close(key)?
        look(file)
        let _ = open(file, key)?
    }
}
BLOOD
cp ends main.blood
blood check
for line in 1 2 3 4; do
    grep -v "// $line\$" ends >main.blood
    if blood check >said 2>&1; then echo "a program compiles without line $line" >&2; exit 1; fi
    grep -q linear_not_consumed said
done
echo "ok"
