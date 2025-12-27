# ocibuild_tar Long Filename Bug Reproduction

Reproduction case for a bug in `ocibuild` where filenames exceeding 100 characters are silently truncated, causing modules to be missing from container images.

## The Bug

`ocibuild_tar` uses POSIX ustar tar format which has a 100-byte limit for the name field. When a filename exceeds 100 characters and cannot be split at a `/` boundary to fit ustar limits, the code silently truncates it instead of raising an error or using an extended tar format.

This causes `.beam` files to be missing from container images with no warning, leading to runtime crashes.

## Real-World Impact

The `ash_authentication` package (version 4.13.4) has a module with a 101-character `.beam` filename:

```
Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam
```

This file is silently dropped from container images, causing:

```
Runtime terminating during boot ({load_failed,
  ['Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options']})
```

## Running the Reproduction

```bash
mix deps.get
mix run repro.exs
```

## Expected Output

```
============================================================
ocibuild_tar long filename bug reproduction
============================================================

STEP 1: Verify module works before packing
─────────────────────────────────────────────
Called AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.hello()
Result: "Hello from the long-named module!"

STEP 2: Locate the compiled .beam file
─────────────────────────────────────────────
Beam file: .../Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam
Filename: Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam
Filename length: 101 bytes (ustar limit: 100)
File size: 1852 bytes

STEP 3: Pack the .beam file with ocibuild_tar
─────────────────────────────────────────────
Created tar archive (5632 bytes)

STEP 4: Analyze tar contents
─────────────────────────────────────────────
Name field: "./app/lib/ocibuild_bug_repro/ebin/Elixir.AshAuthentication.Strategy.Password.Authentication.Strategi"
Name field length: 100 bytes
Prefix field: ""
Stored file size: 1852 bytes

Reconstructed path: "./app/lib/ocibuild_bug_repro/ebin/Elixir.AshAuthentication.Strategy.Password.Authentication.Strategi"
Expected path:      "./app/lib/ocibuild_bug_repro/ebin/Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam"

STEP 5: Bug analysis
─────────────────────────────────────────────
BUG CONFIRMED: Path was truncated!

Expected filename: Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam
Stored as:         Elixir.AshAuthentication.Strategy.Password.Authentication.Strategi
Lost: 35 bytes from path

STEP 6: Demonstrate module loading failure
─────────────────────────────────────────────
Container would have: Elixir.AshAuthentication.Strategy.Password.Authentication.Strategi
Container needs:      Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam

Module load test result: ERROR:nofile

============================================================
CONCLUSION: The bug is confirmed!

The module's .beam file was silently truncated from:
  Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam
to:
  Elixir.AshAuthentication.Strategy.Password.Authentication.Strategi

When the BEAM VM tries to load the module, it looks for:
  Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options.beam
but only finds:
  Elixir.AshAuthentication.Strategy.Password.Authentication.Strategi

This causes runtime crashes like:
  Runtime terminating during boot ({load_failed,
    ['Elixir.AshAuthentication.Strategy.Password.Authentication.Strategies.Password.Resettable.Options']})
============================================================
```

## Root Cause

In `ocibuild_tar.erl` lines 287-290, when a path can't be split at a `/` boundary to fit ustar limits, it silently truncates:

```erlang
_ ->
    %% Truncate if we can't split properly
    {<<>>, binary:part(Name, 0, min(byte_size(Name), ?NAME_SIZE))}
```

## Environment

- ocibuild: 0.5.0
- Elixir: 1.18.2
- Erlang/OTP: 27

## Suggested Fixes

1. **Raise an error** when a filename exceeds 100 characters and can't be split
2. **Use PAX extended headers** (which support arbitrary length names) when ustar limits are exceeded
