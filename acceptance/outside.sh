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
here() { sed "s|url: \"https://github.com/gortech/encage\", branch: \"main\"|url: \"file://$repo\", rev: \"$rev\"|"; }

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
block 1 | here | grep -v 'encage.awslc' >"$work/pure/package.blood"
block 2 | sed 's/encage.awslc.Sys, encage.awslc.Live/encage.Unaudited/; s/new_post_quantum/new_x25519/' >"$work/pure/main.blood"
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
echo mine | cmp - cut.part

# A limit on the size of a file, far below that of this one, stands for a full disk.
echo mine >full
if (trap '' XFSZ && ulimit -f 100 && ./file encrypt "$public" plain full 2>said); then echo "a full disk was not noticed" >&2; exit 1; fi
grep -q 'File too large' said
echo mine | cmp - full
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

# Parts of a file from age, without what comes before them. The second part lies in two pieces.
same_part() { ./file part "$1" "$2" "$3" "$4" >part; tail -c "+$(($3 + 1))" plain | head -c "$4" | cmp - part; }
for asked in "0 100" "65500 100" "299900 100" "299900 1000"; do same_part key.txt theirs.age ${asked% *} ${asked#* }; done
for start in 300000 18446744073709551615; do
    ./file part key.txt theirs.age "$start" 10 >part
    test ! -s part
done
printf 'wrong\nright' | same_part no-such-file locked10.age 65500 100 2>/dev/null
no_part() { if ./file part key.txt "$1" "$2" 100 >part 2>said; then echo "a part of $1 was printed" >&2; exit 1; fi; test ! -s part; }
no_part cut.age 0
grep -q Payload said
# Damage only matters to whoever reads that part. Here it is in the second piece.
cp theirs.age damaged.age
head -c 8 /dev/zero | dd of=damaged.age bs=1 seek=70000 conv=notrunc 2>/dev/null
same_part key.txt damaged.age 0 100
no_part damaged.age 66000
grep -q Payload said
age -a -r "$public" -o text.age plain
no_part text.age 0
grep -q TextForm said
printf 'age-encryption.org/v1\n' >short.age
no_part short.age 0
grep -q Header said
if ./file part key.txt theirs.age 1 x 2>said; then echo "a length that is no number was accepted" >&2; exit 1; fi
grep -q 'part KEY-FILE' said

# What is left of a damaged file, with zeros in the place of the second piece, and of one that is cut off.
rescued() { rm -f rescued; if ./file rescue key.txt "$1" rescued 2>said; then echo "$1 is not called damaged" >&2; exit 1; fi; grep -q 'this file is damaged' said; }
rescued damaged.age
grep -q 'damaged: 65536 zeros from 65536 on' said
if grep -q 'end is missing' said; then echo "the end of damaged.age was not seen" >&2; exit 1; fi
{ head -c 65536 plain; head -c 65536 /dev/zero; tail -c +131073 plain; } | cmp - rescued
rescued cut.age
grep -q 'end is missing' said
head -c 196608 plain >start
head -c 196608 rescued | cmp - start
./file rescue key.txt theirs.age whole 2>said
cmp whole plain
test ! -s said
printf 'right\n' | ./file rescue no-such-file locked10.age unlocked 2>said
cmp unlocked plain
# It never replaces a file, not even the damaged one.
cp cut.age before.age
for there in whole ./cut.age; do
    if ./file rescue key.txt cut.age "$there" 2>said; then echo "$there was replaced" >&2; exit 1; fi
    grep -q 'File exists' said
done
cmp whole plain
cmp cut.age before.age
if ./file rescue key.txt plain nothing 2>said; then echo "a file that is no age file was rescued" >&2; exit 1; fi
test ! -e nothing
test ! -e nothing.part

# An encryptor that could be cloned would use the same nonces twice.
cat >"$work/pure/main.blood" <<'BLOOD'
namespace hello

fn main() fails { encage.Error } {
    provide { std.sys.Host, encage.Unaudited } {
        let out = std.bytes.Bytes.new()
        let first = encage.Encryptor.start([encage.Identity.new_x25519()?.recipient()?], .Binary, mut out)?
        let second = first.clone()
        encage.Encryptor.cancel(move first)
        encage.Encryptor.cancel(move second)
    }
}
BLOOD
cd "$work/pure"
if blood check >said 2>&1; then echo "an encryptor can be cloned" >&2; exit 1; fi
grep -q not_copyable said

# This program compiles, but without any one of the numbered lines it forgets to end a file.
cat >ends <<'BLOOD'
namespace hello

fn look(file: [u8]) needs { encage.Crypto } {
    let d = encage.Decryptor.start_without_keys()
    let _ = try d.push(file, mut std.bytes.Bytes.new())
    encage.Decryptor.cancel(move d) // 1
}

fn open(file: [u8], key: encage.Identity) -> Vec<u8> needs { encage.Crypto } fails { encage.Error } {
    let out = std.bytes.Bytes.new()
    let d = encage.Decryptor.start([key.clone()])
    {
        errdefer encage.Decryptor.cancel(move d) // 2
        for byte in file { d.push([byte], mut out)? }
    }
    encage.Decryptor.finish(move d, mut out)?
    out.into_vec()
}

fn begin(key: encage.Identity) needs { std.sys.Random, encage.Crypto } fails { encage.Error } {
    let e = encage.Encryptor.start([key.recipient()?], .Binary, mut std.bytes.Bytes.new())?
    encage.Encryptor.cancel(move e) // 3
}

fn close(key: encage.Identity) -> Vec<u8> needs { std.sys.Random, encage.Crypto } fails { encage.Error } {
    let out = std.bytes.Bytes.new()
    let e = encage.Encryptor.start([key.recipient()?], .Binary, mut out)?
    {
        errdefer encage.Encryptor.cancel(move e) // 4
        for byte in b"hello" { e.push([byte], mut out)? }
    }
    encage.Encryptor.finish(move e, mut out)?
    out.into_vec()
}

fn size(file: [u8], key: encage.Identity) -> u64 needs { encage.Crypto } fails { encage.Error } {
    let d = encage.Decryptor.start([key.clone()])
    let last: Option<encage.Span> = .None
    {
        errdefer encage.Decryptor.cancel(move d)
        d.push(file, mut std.bytes.Bytes.new())?
        last = d.last_piece(file.len())?
    }
    let span = last ?? encage.Span { at: 0, len: 0 }
    let reader = encage.Decryptor.reader(move d, file.len(), file[span.at..span.at + span.len])?
    let size = reader.len()
    encage.Reader.close(move reader) // 5
    size
}

fn main() fails { encage.Error } {
    provide { std.sys.Host, encage.Unaudited } {
        let key = encage.Identity.new_x25519()?
        begin(key)?
        let file = close(key)?
        look(file)
        let _ = open(file, key)?
        let _ = size(file, key)?
    }
}
BLOOD
cp ends main.blood
blood check
for line in 1 2 3 4 5; do
    grep -v "// $line\$" ends >main.blood
    if blood check >said 2>&1; then echo "a program compiles without line $line" >&2; exit 1; fi
    grep -q linear_not_consumed said
done
echo "ok"
