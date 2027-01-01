<div align="center">

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
    <img src="docs/assets/logo.svg" alt="encage" width="400">
  </picture>
</h1>

**Encrypt and decrypt files, compatible with [age](https://age-encryption.org).**

A library for [Blood](https://github.com/anomalyco/blood). It reads and writes the [age file format](https://c2sp.org/age).

[![Tests](https://github.com/gortech/encage/actions/workflows/tests.yml/badge.svg)](https://github.com/gortech/encage/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-dc1f3a)](LICENSE)

[Get started](#get-started) · [Cryptography](#choose-the-cryptography) · [Keys](#keys) · [Large files](#large-files) · [Limits](#what-you-should-know)

</div>

> [!WARNING]
> **Do not protect anything important with this library.** Nobody has audited it. Blood is at an early stage, and its own
> cryptography is unaudited as well. Blood itself says not to use it in production. Choosing AWS-LC replaces that
> cryptography, but it does not make this library, or its connection to AWS-LC, audited.

## Highlights

- **Works both ways with age.** It opens what the original age wrote, and age opens what it writes. The tests check this
  with age itself, and with every official test file.
- **Post-quantum keys.** They also protect against somebody who copies a file today and has a quantum computer later.
- **You choose the cryptography.** Use [AWS-LC](https://github.com/aws/aws-lc), or stay
  [without any C code](#choose-the-cryptography).
- **Files of any size.** [Piece by piece](#large-files), the memory it needs does not grow with the file.

## Get started

You need [Blood 0.0.30](https://github.com/anomalyco/blood#get-started). Run `blood new hello`, and replace its
`package.blood` with this:

```rust
Package {
    name: "hello"
    entry: "hello.main"
    caps: [.Random, .Stdio]
    deps: [
        Dep { name: "encage", source: .Git { url: "https://github.com/gortech/encage", branch: "main", path: "encage" }, caps: [.Random] }
        Dep { name: "encage.awslc", source: .Git { url: "https://github.com/gortech/encage", branch: "main", path: "encage/awslc" }, caps: [.Random], allow_ffi: true }
    ]
}
```

Put this into `main.blood`:

```rust
namespace hello

fn main() fails { encage.Error, std.sys.IoError } {
    provide { std.sys.Host, encage.awslc.Sys, encage.awslc.Live } {
        let key = encage.Identity.new_post_quantum()?
        let file = encage.encrypt(b"Hello from Blood\n", [key.recipient()?])?
        std.sys.Stdio.write_out(encage.decrypt(file, [key])?)?
    }
}
```

Then run `blood pkg lock` and `blood run`.

## Choose the cryptography

The library never chooses for you. Your program installs one of these:

| Install | What it is | X25519 keys and passphrases | Post-quantum keys |
|---|---|---|---|
| `encage.awslc.Sys, encage.awslc.Live` | [AWS-LC](https://github.com/aws/aws-lc), Amazon's C library | yes | yes |
| `encage.Unaudited` | Blood's own, without any C code | yes | no, they fail with `Unsupported` |

Without `encage.awslc` in your `package.blood`, no C code gets into your program.

## Keys

| To encrypt for | Use |
|---|---|
| A public key, `age1…` or `age1pq1…` | `encage.Recipient.parse(text)` |
| Your own key | `key.recipient()` |
| Everybody who knows a passphrase | `encage.Recipient.from_passphrase(text)`, as the only recipient |

| To decrypt with | Use |
|---|---|
| A new key | `encage.Identity.new_post_quantum()` or `encage.Identity.new_x25519()`. Save what `key.reveal()` gives. |
| A secret key, `AGE-SECRET-KEY-…` | `encage.Identity.parse(text)` |
| A key file from `age-keygen` | `encage.identities_in(text)` |
| A passphrase | `encage.Identity.from_passphrase(text)` |

To open a file for a post-quantum key, age needs version 1.3. One file cannot be for both kinds of keys, because the older
kind would undo the protection.

## Large files

`encrypt` and `decrypt` need the whole file in memory. For a large file, use `Encryptor` and `Decryptor`. You give them the
file piece by piece, and they add what is ready to a buffer of yours, so the memory they need does not grow with the file.
The [example](examples/file/main.blood) shows both. Download this repository to run it:

```sh
age-keygen -o key.txt
blood run examples/file -- encrypt "$(age-keygen -y key.txt)" LICENSE LICENSE.age
blood run examples/file -- decrypt key.txt LICENSE.age LICENSE.copy
blood run examples/file -- part key.txt LICENSE.age 0 11
blood run examples/file -- rescue key.txt LICENSE.age LICENSE.rescued
```

**Ask for a passphrase only when a file needs one.** Start with `Decryptor.start_without_keys()`, and push the file until
`locks()` shows which kinds of keys open it. Then give a key with `unlock`. After a wrong passphrase, call `unlock` again
with the next one. The locks are only a claim until a key has opened the file, because anybody can change them.

**End every file.** Call `finish` when it is complete, and `cancel` when your program gives up, for example because the disk
is full. Otherwise your program does not compile. `cancel` does not remove a half-written file. That stays your job.

**When decrypting fails or you call `cancel`, discard what you already have.** Every piece is genuine, but only the end shows
whether the file is complete. The example writes to a second file first, and renames it at the end.

### Read only a part

To get a few bytes from the middle of a large file, you do not need what comes before them. `Reader` says which bytes of
the encrypted file it needs, your program fetches them, for example from a storage provider, and `Reader` decrypts them:

1. Push the start of the file into a `Decryptor`, in steps of at most 64 KiB, until `last_piece` says where the last piece
   of the file is.
2. Fetch the last piece and give it to `Decryptor.reader`. It proves how long the contents are, and you get a `Reader`.
3. For each part, `span` says what to fetch, and `open` decrypts it. A file consists of pieces of 64 KiB, and even a small
   part needs one or two whole ones.
4. Call `close` at the end. Without it, your program does not compile.

Every byte you get is genuine and from the right place. But only the last piece and the pieces you read are checked, so
**damage anywhere else stays unnoticed.** A part is in memory as a whole, so read a large one in several steps. Files in
text form fail with `TextForm`, and you can only decrypt them from the start.

### Rescue a damaged file

Normal decryption stops at the first damaged piece. But every piece of 64 KiB is encrypted on its own, so the others are
often still good. To get them back:

1. Call `allow_damage` on a new `Decryptor`, and push the whole file as usual. Each damaged piece gives zeros instead, so
   everything after it stays in its place.
2. End with `finish_damaged` instead of `finish`. It lists the `holes` with zeros, and says whether the file is `intact`
   and whether its real end was seen. If not, the output can be longer or shorter than the original.

Some damage costs more than one piece:

- **A damaged header, or damage in the 16 bytes after it:** nothing can be rescued, because no piece opens without them.
- **Bytes that are missing in the middle or were added there:** they move everything after them, and a piece that is not in
  its place is lost.
- **Bytes that were added at the end:** the last piece is lost if it is shorter than 64 KiB, as in most files.
- **Text form:** works only while the text itself is still valid.

If not one piece is good, `finish_damaged` fails with `Payload`. **Whoever can damage a file also chooses what is missing**,
so use this only when normal decryption fails and you have no other copy.

## What you should know

- **It does not say who wrote a file.** Anybody who knows your public key can encrypt a file for you. Sign your files if
  that matters.
- **A passphrase needs memory:** 256 MiB in files that age makes. A file from somebody else can ask for up to 4 GiB, so
  more than 256 MiB fails with `WorkFactor` until you allow it with `identity.with_limit(22)`.
- **A file has at most 1,024 recipients,** as with age.
- **A wrong passphrase looks like a wrong key.** Both give `NoMatch`.
- **Secrets stay in memory for a while.** Keys and passphrases never appear in an error or when you print a value.
  `finish`, `cancel` and `close` erase the key of the file, but copies from calculating and using it can remain, and the
  keys you give the library are not erased.
- **A crash erases nothing,** and neither does Ctrl+C. If that matters, your program can catch Ctrl+C and, with a little C
  code, turn off core dumps, which can save the keys to the disk after a crash. An encrypted disk also protects what the
  system moves there.
- **Blood overlooks a forgotten end in rare cases.** So do not put a call that can fail inside a call that takes an
  `Encryptor`, a `Decryptor` or a `Reader`, such as `finish`. Call it before.
- **It can only ask for random numbers.** It cannot open files, use the network or start other programs, and Blood checks
  that. Whatever needs more, such as plugins or hardware keys, belongs in a package of its own. AWS-LC is C code, which
  Blood cannot check.
- **Not included:** a command line, hardware keys, plugins and SSH keys.
- **Tested on Linux with x86-64.** The AWS-LC part is also set up for Linux and macOS on ARM, but nobody has tried it there.

## Tests

```sh
blood test --skip-tag age    # every official test file, with both kinds of cryptography
blood test --tag age         # both ways with the original age, which must be 1.3.2 or newer
acceptance/outside.sh        # the last commit, as your program would install it
```

## Bugs and ideas

Bug reports and ideas are welcome: [open an issue](https://github.com/gortech/encage/issues). Pull requests are not accepted.

## License

[MIT](LICENSE)
