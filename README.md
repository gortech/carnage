# carnage

**Encrypt files in [Blood](https://github.com/anomalyco/blood) that everybody can open with [age](https://age-encryption.org).**

A library for the [age file format](https://c2sp.org/age): it writes files that the original age opens, and opens files
that the original age wrote.

[![Tests](https://github.com/gortech/carnage/actions/workflows/tests.yml/badge.svg)](https://github.com/gortech/carnage/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-dc1f3a)](LICENSE)

> [!WARNING]
> **Do not protect anything important with this library.** Nobody has audited it. Blood is at an early stage, and its own
> cryptography is unaudited as well. Blood itself says not to use it in production. Choosing AWS-LC replaces that
> cryptography, but it does not make this library, or its connection to AWS-LC, audited.

## Get started

You need [Blood 0.0.28](https://github.com/anomalyco/blood#get-started). Run `blood new hello`, and replace its
`package.blood` with this:

```rust
Package {
    name: "hello"
    entry: "hello.main"
    caps: [.Random, .Stdio]
    deps: [
        Dep { name: "carnage", source: .Git { url: "https://github.com/gortech/carnage", branch: "main", path: "carnage" }, caps: [.Random] }
        Dep { name: "carnage.awslc", source: .Git { url: "https://github.com/gortech/carnage", branch: "main", path: "carnage/awslc" }, caps: [.Random], allow_ffi: true }
    ]
}
```

Put this into `main.blood`:

```rust
namespace hello

fn main() fails { carnage.Error, std.sys.IoError } {
    provide { std.sys.Host, carnage.awslc.Sys, carnage.awslc.Live } {
        let key = carnage.Identity.new_post_quantum()?
        let file = carnage.encrypt(b"Hello from Blood\n", [key.recipient()?])?
        std.sys.Stdio.write_out(carnage.decrypt(file, [key])?)?
    }
}
```

Then run `blood pkg lock` and `blood run`.

## Choose the cryptography

The library never chooses for you. Your program installs one of these:

| Install | What it is | X25519 keys and passphrases | Post-quantum keys |
|---|---|---|---|
| `carnage.awslc.Sys, carnage.awslc.Live` | [AWS-LC](https://github.com/aws/aws-lc), Amazon's C library | yes | yes |
| `carnage.Unaudited` | Blood's own, without any C code | yes | no, they fail with `Unsupported` |

Without `carnage.awslc` in your `package.blood`, no C code gets into your program.

## Keys

| To encrypt for | Use |
|---|---|
| A public key, `age1…` or `age1pq1…` | `carnage.Recipient.parse(text)` |
| Your own key | `key.recipient()` |
| Everybody who knows a passphrase | `carnage.Recipient.from_passphrase(text)`, as the only recipient |

| To decrypt with | Use |
|---|---|
| A new key | `carnage.Identity.new_post_quantum()` or `carnage.Identity.new_x25519()`. Save what `key.reveal()` gives. |
| A secret key, `AGE-SECRET-KEY-…` | `carnage.Identity.parse(text)` |
| A key file from `age-keygen` | `carnage.identities_in(text)` |
| A passphrase | `carnage.Identity.from_passphrase(text)` |

Post-quantum keys also protect against somebody who copies a file today and has a quantum computer later. To open such a
file, age needs version 1.3. One file cannot be for both kinds of keys, because the older kind would undo the protection.

## Large files

`encrypt` and `decrypt` need the whole file in memory. For a large file, use `Encryptor` and `Decryptor`. You give them the
file piece by piece, and they add what is ready to a buffer of yours, so the memory they need does not grow with the file.
The [example](examples/file/main.blood) shows both. Download this repository to run it:

```sh
age-keygen -o key.txt
blood run examples/file -- encrypt "$(age-keygen -y key.txt)" LICENSE LICENSE.age
blood run examples/file -- decrypt key.txt LICENSE.age LICENSE.copy
```

**When decrypting fails, discard what you already have.** Every piece is genuine, but only the end shows whether the file is
complete. The example writes to a second file first, and renames it at the end.

## What you should know

- **It does not say who wrote a file.** Anybody who knows your public key can encrypt a file for you. Sign your files if
  that matters.
- **A passphrase needs memory:** 256 MiB in files that age makes. A file from somebody else can ask for up to 4 GiB, so
  more than 256 MiB fails with `WorkFactor` until you allow it with `identity.with_limit(22)`.
- **A file has at most 1,024 recipients,** as with age.
- **A wrong passphrase looks like a wrong key.** Both give `NoMatch`.
- **Secrets stay in memory for a while.** Keys and passphrases never appear in an error or when you print a value. The
  library erases the keys it calculates, but not the ones you give it, and Blood cannot promise that no copy remains.
- **Not included:** a command line, reading from the middle of a file, hardware keys, plugins and SSH keys.
- **Tested on Linux with x86-64.** The AWS-LC part is also set up for Linux and macOS on ARM, but nobody has tried it there.

## Tests

```sh
blood test --skip-tag age    # every official test file, with both kinds of cryptography
blood test --tag age         # both ways with the original age, which must be 1.3.2 or newer
acceptance/outside.sh        # the last commit, as your program would install it
```
