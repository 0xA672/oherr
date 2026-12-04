# oherr

**A Rust-style `Result` type for Ada. (Oh, error!)**

[![License](https://img.shields.io/badge/license-MIT%20OR%20Apache--2.0-blue)](./LICENSE)
[![Ada](https://img.shields.io/badge/Language-Ada-00a2e1?logo=Ada)](https://www.ada-lang.io/)

Requires an Ada 2012 (or later) compiler. The library calls GNAT's runtime
unit `System.Atomic_Counters` for its atomic reference count, so GNAT is
required today; everything else is standard Ada. Developed and tested with
GNAT 16.1, with both the library and the test project built at the Ada 2012
language level (`-gnat12`).

# Usage – Instantiation

The functional unit is the generic child package `Oherr.Result`, so a with
clause mirrors the crate name. Because it is generic, instantiate it with your
concrete types first:

```ada
with Oherr.Result;

package Integer_Result is new Oherr.Result
  (Success_Type => Integer,
   Error_Type   => String);

-- Now use Integer_Result.Result, Integer_Result.Ok, etc.
```

For readability, you can rename this instantiation:

```ada
package Result_Int is new Oherr.Result (Integer, String);
use Result_Int;
```

An instantiation declared at library level is the most useful form: it gives
one `Result` type (and one `Unwrap_Error`) shared by every unit that needs it.

## Quick Start

```ada
with Ada.Text_IO; use Ada.Text_IO;
with Oherr.Result;

procedure Demo is
   package Int_Result is new Oherr.Result (Integer, String);
   use Int_Result;

   function Parse_Int (S : String) return Result is
   begin
      return Ok (Integer'Value (S));
   exception
      when others =>
         return Err ("Not a valid integer");
   end Parse_Int;

   function Double_If_Even (N : Integer) return Result is
   begin
      if N mod 2 = 0 then
         return Ok (N * 2);
      else
         return Err ("Only even numbers allowed");
      end if;
   end Double_If_Even;

   R : Result := Parse_Int ("4");
begin
   --  Chain with And_Then.  Callbacks are anonymous access-to-subprogram
   --  parameters, so local subprograms like Double_If_Even are legal here.
   R := And_Then (R, Double_If_Even'Access);

   --  Unwrap or handle the error
   Put_Line ("Value: " & Integer'Image (Unwrap (R)));
exception
   when Unwrap_Error =>
      Put_Line ("Something went wrong!");
end Demo;
```

> **Prefix notation:** `R.And_Then (F'Access)` requires `Result` to be a tagged
> type, so it is only accepted with GNAT's `-gnatX` switch. The library keeps
> `Result` untagged (no dispatch, no tag assignment on copy), so call the
> combinators in normal call notation, or nest them:
> `Unwrap (And_Then (Map (R, F'Access), G'Access))`.

# API Reference

## Generic formal parameters

```ada
generic
   type Success_Type is private;
   type Error_Type (<>) is private;
   with function "=" (L, R : Success_Type) return Boolean is <>;
   with function "=" (L, R : Error_Type) return Boolean is <>;
   Max_Inline_Error_Size : Ada.Streams.Stream_Element_Count := 0;
package Oherr.Result is ...
```

The two `"="` formals use `is <>`, so they default to the visible `"="` of the
actual types. A type whose `"="` is not directly visible (or a limited type)
needs an explicit actual — the Ada analogue of Rust requiring `PartialEq`.

`Max_Inline_Error_Size` selects the error storage strategy; see
[Storage and performance](#storage-and-performance). The default (`0`) puts
every error payload on the heap behind a reference count.

Contract details that Ada cannot express formally, but that the implementation
enforces or relies on:

| Rule | Why |
|------|-----|
| `Success_Type` must be **definite** | The formal is a definite private type, so an indefinite actual (e.g. `String`) is rejected at instantiation by RM 12.5.1(6). |
| `Error_Type` may be **indefinite** (e.g. `String`), but must be **non-limited** | It is stored behind an access value, and inline storage needs `'Output`/`'Input`. A record containing a task or a protected object is limited, so it is rejected at instantiation (RM 12.5.1(16)) — it cannot be used in either storage strategy. |

## Main types

| Name | Description |
|------|-------------|
| `Result` | A discriminated record holding either a `Success_Type` value (`Success = True`) or an `Error_Type` error (`Success = False`). Constructed via `Ok` or `Err`. |
| `Unwrap_Error` | Exception raised when an extracting operation asks for the variant that is not there. |
| `Invalid_Result` | Exception raised when an operation needs the error payload and there is none (uninitialized `Result`). |

Callbacks are *anonymous* access-to-subprogram parameters, declared
`not null access function ...`. Two consequences worth knowing:

* local (nested) subprograms may be passed directly — named
  access-to-subprogram types would have required them to be library-level;
* passing `null` is a compile-time error, so no combinator can fault on a null
  callback.

If you need to *store* a callback rather than pass it, declare your own
`access all function` type and wrap the call. The library does not export
reusable callback types, because a named access type declared at library level
cannot designate a nested subprogram.

## Constructors

**`function Ok (Value : Success_Type) return Result`**
Create a successful `Result` containing `Value`.

**`function Err (Error : Error_Type) return Result`**
Create an error `Result` containing `Error`.

## Checkers

**`function Is_Ok (R : Result) return Boolean`**
Returns `True` if `R` holds a success value.

**`function Is_Err (R : Result) return Boolean`**
Returns `True` if `R` holds an error (including the uninitialized state).

**`function Is_Ok_And (R : Result; Pred : not null access function (Value : Success_Type) return Boolean) return Boolean`**
`True` only if `R` is `Ok` **and** `Pred` accepts the value.

**`function Is_Err_And (R : Result; Pred : not null access function (Error : Error_Type) return Boolean) return Boolean`**
`True` only if `R` is `Err` **and** `Pred` accepts the error. Raises
`Invalid_Result` for an uninitialized `Result`.

## Extracting values

**`function Unwrap (R : Result) return Success_Type`**
Returns the contained success value. Raises `Unwrap_Error` (with a message) if
`R` is an error or uninitialized.

**`function Unwrap_Or (R : Result; Default : Success_Type) return Success_Type`**
Returns the success value if `Is_Ok (R)`, otherwise returns `Default`.
`Default` is evaluated eagerly at the call site.

**`function Unwrap_Or_Else (R : Result; Default : not null access function return Success_Type) return Success_Type`**
Lazy counterpart of `Unwrap_Or`: `Default` is called only when `R` is an error.
Use this when building the default is expensive.

**`function Unwrap_Err (R : Result) return Error_Type`**
Returns the contained error. Raises `Unwrap_Error` if `R` is `Ok`, and
`Invalid_Result` if `R` is uninitialized.

**`function Expect (R : Result; Message : String) return Success_Type`**
Like `Unwrap`, but raises `Unwrap_Error` with `Message`.

**`function Expect_Err (R : Result; Message : String) return Error_Type`**
Like `Unwrap_Err`, but the caller's `Message` is what a reader sees. Raises
`Unwrap_Error` with `Message` both for an `Ok` result **and** for an
uninitialized one — unlike `Unwrap_Err`, which raises `Invalid_Result` for the
uninitialized state. The `Expect` forms exist to explain a failure, so they
always use the caller's message.

## Combinators

**`function Map (R : Result; F : not null access function (Value : Success_Type) return Success_Type) return Result`**
If `R` is success, returns `Ok (F (Value))`. Otherwise propagates the error
unchanged.

**`function Map_Err (R : Result; F : not null access function (Error : Error_Type) return Error_Type) return Result`**
If `R` is an error, returns `Err (F (Error))`. If `R` is a success, returns `R`
unchanged. An uninitialized `Result` has no error to transform, so it raises
`Invalid_Result`.

**`function And_Then (R : Result; F : not null access function (Value : Success_Type) return Result) return Result`**
Chains a fallible operation. If `R` is success, returns `F (Value)`.
If `R` is an error, returns the error unchanged (short-circuit).

**`function Or_Else (R : Result; Default : Result) return Result`**
If `R` is success, returns `R`. Otherwise returns `Default`.

**`function Or_Else_Lazy (R : Result; F : not null access function return Result) return Result`**
Lazy counterpart of `Or_Else`: `F` is called only when `R` is an error.

**`procedure Match (R : Result; Ok_Handler : not null access procedure (Value : Success_Type); Err_Handler : not null access procedure (Error : Error_Type))`**
Pattern matching on the result. Calls `Ok_Handler` with the success value, or
`Err_Handler` with the error. Raises `Invalid_Result` for an uninitialized
`Result` (there is no error value to pass).

## Equality

**`function "=" (L, R : Result) return Boolean`**
`Ok = Ok` when the success values are equal; `Err = Err` when the error values
are equal; `Ok /= Err`. Two uninitialized `Result`s are equal to each other,
and an uninitialized `Result` never equals an `Err` `Result`. Comparison always
goes through the generic `"="`, even when the two results share one payload, so
an `"="` that is not reflexive (on `Float`, where `NaN /= NaN`, for instance)
is honoured.

## Diagnostics

For tests and benchmarks only; not part of the value semantics.

**`function Payloads_Created return Natural`**
Number of error payloads this instantiation has allocated on the heap. A heap
payload costs two allocations: a control block and the element object.

**`function Payloads_Released return Natural`**
Number of payloads freed again, i.e. payloads whose reference count reached
zero.

Both counters are atomic and wrap modulo 2**31, so use them as deltas within a
run (`Created - Released` is the number alive only until the wrap). They are
diagnostics, not part of the value semantics.

**`function Payload_Is_Inline (R : Result) return Boolean`**
`True` when `R` is an error whose payload lives inside the `Result` itself.

## Exceptions

- **`Unwrap_Error`** – raised by `Unwrap`, `Unwrap_Err`, `Expect` and
  `Expect_Err` when the requested variant is absent. The message says which
  case was hit, or is the caller's `Message` for `Expect`/`Expect_Err`.
- **`Invalid_Result`** – raised when an operation needs the error payload and
  the `Result` has none: an uninitialized object, or `Is_Err_And` / `Match` /
  `Map_Err` / `Unwrap_Err` on a `Result` that was never given a value.

For a `Result` that holds a value or an error, the combinators raise nothing
themselves; they propagate exceptions raised by your callbacks unchanged. The
exception is the uninitialized state: `Map_Err`, `Match` and `Is_Err_And` need
the error payload, so they raise `Invalid_Result` there. `Map`, `And_Then`,
`Or_Else`, `Or_Else_Lazy`, `Is_Ok` and `Is_Err` treat the uninitialized state
as a plain error and propagate it.

**Exceptions are per-instantiation.** Each instantiation declares its own
`Unwrap_Error` and `Invalid_Result`, and they are distinct types at runtime.
Catch the one belonging to the instance you use:

```ada
exception
   when Int_Result.Unwrap_Error => ...
```

A handler for another instance's `Unwrap_Error` will not catch this one.

## Uninitialized results

The discriminants default to the error variant, so:

```ada
R : Result;              --  an Err result with no error payload
```

This is deliberate: a forgotten initialization must never look like a success.
`Is_Err` is `True`, `Unwrap` raises `Unwrap_Error`, and the operations that
need the payload raise `Invalid_Result` rather than reading a stale one. An
unconstrained object with default discriminants can still be assigned either
variant later:

```ada
R : Result;      --  Err, no payload
R := Ok (1);     --  fine
R := Err ("x");  --  fine
```

# Storage and performance

`Result` is a by-reference composite (RM 6.2: it has a component of a
by-reference type, the controlled payload), so parameters and function results
are passed by reference and function returns are built in place:
`R := And_Then (Map (R, F'Access), G'Access)` performs no intermediate copy on
the success path, and the variant branch is a single flag test. Do not wrap
`Result` in `access` to "avoid copying" — it does not copy. `Ok`, `Is_Ok`,
`Is_Err`, `Unwrap`, `Unwrap_Or` and `"="` carry `pragma Inline`; add `-gnatn`
(and `-O2`/`-O3`) in your own build to have them fold into call sites. The
figures below were measured with `-O2` and without `-gnatn`.

## Heap storage (default, `Max_Inline_Error_Size => 0`)

Two allocations per heap-stored `Err`: one control block (atomic reference
count plus element pointer) and one element object — Ada cannot put an
indefinite element inside the control block, since a record component needs a
definite subtype. **Copying an error-carrying `Result` allocates nothing**: the
copy shares the payload behind a refcount bump. Rust's `Result<_, Box<E>>`
would clone or borrow.

Sharing is invisible through the API because nothing hands out a mutable view
of a payload: `Unwrap_Err` and `Match` produce copies. If `Error_Type` itself
contains access values, those copies share the pointees, so mutating a pointee
is observable — exactly as it would be with any Ada assignment of that type.

The count is atomic (`System.Atomic_Counters`, a GNAT runtime unit), so
distinct copies may be used from distinct tasks, including constructing errors
concurrently.

## Inline storage (`Max_Inline_Error_Size => N`, N > 0)

`Err` serializes the error with `'Output` into an N-element buffer inside the
`Result`; if the image does not fit, it falls back to the heap. Errors kept
inline cause **no heap traffic at all**:

The heap strategy never serializes anything, so with the default
`Max_Inline_Error_Size => 0` an `Error_Type`'s stream attributes are never
invoked (and need not behave well).

```ada
package Small_Result is new Oherr.Result
  (Integer, String, Max_Inline_Error_Size => 64);
```

Measured with `tests/oherr_bench.adb` (200_000 iterations, GNAT 16.1, `-O2`,
x86-64). Each case reports its own payload-allocation count:

| Case | Heap storage | Inline storage (64 B) |
|------|--------------|------------------------|
| `Err` + read back | ~74 ns/op, 200 000 payloads (2 mallocs each) | ~97 ns/op, **0 allocations** |
| copy of an `Err` | ~23 ns/op, 0 allocations | ~13 ns/op, 0 allocations |
| `Ok` + `Map` + `And_Then` | ~70 ns/op, 0 allocations | — |

The harness prints each case as `<label>: <ns> ns/op <n> allocs`, where `n` is
`Payloads_Created` for that case (payloads, not malloc calls).

The reproducible difference is the **allocation count**, not speed: constructing
and reading back a small error through `'Output`/`'Input` costs slightly more
than two mallocs here, and only the copy case is clearly faster. Choose inline
storage when *not allocating* matters (hard real-time, no-heap profiles,
allocator contention), not when chasing throughput. A larger N trades `Result`
size for fewer spills; run the harness to tune it on your target.

Inline storage has a real semantic cost: `'Output`/`'Input` is a faithful copy
only for types whose stream attributes preserve value semantics. It is **not**
sound for controlled types that own resources (the stream image carries access
values, so reconstruction would alias, not copy) and not for types containing
tasks. The default heap storage has no such restriction — it copies through the
type's own assignment.

# Thread safety

`Result` has value semantics. Distinct copies may be used from distinct tasks:
the payload reference count and the diagnostic counters are atomic, and no
other state is shared, so building and copying errors concurrently is safe —
provided your own `Success_Type` and `Error_Type` are safe to copy and finalize
concurrently on distinct objects, since the library calls their `Adjust` and
`Finalize` on the copying paths. As for any object with mutable parts, a
*single* `Result` object must not be accessed concurrently without external
synchronization. With inline storage the payload is a byte buffer inside the
object, so copies share nothing at all.

# Building and testing

```sh
alr build
alr test            # builds tests/oherr_tests.gpr and runs the driver
```

`alr test` runs the actions declared in `alire.toml`; they go through
`alr exec` so the toolchain is found even when it is not on your PATH. The test
project compiles `../src` directly, so it needs neither a prior `alr build` nor
Alire's generated config project — it also builds with plain `gprbuild` on a
clean checkout.

The driver is self-contained (no framework dependency) and exits non-zero when
a check fails:

```sh
gprbuild -P tests/oherr_tests.gpr && ./tests/bin/oherr_tests
```

`tests/` exercises every public operation, chain short-circuiting, the
uninitialized state, per-instance exceptions, local callbacks passed from
nested scopes, large indefinite payloads, controlled-type copy and
finalization, allocation counts and release accounting for both storage
strategies, inline spill-over, the allocation rollback when a payload copy
raises, and copying an error payload into another task. It ends with a
whole-run check that every payload created was released.

The benchmark is a second main in the same project. The test project pins
`-O2` (gprbuild does not rebuild when only command-line switches change, so a
benchmark left "up to date" would silently measure unoptimized code):

```sh
gprbuild -P tests/oherr_tests.gpr
./tests/bin/oherr_bench
```

# Known limitations

* `Map` cannot change the success type (`Map : (Ok T) -> Ok T`). Ada generics
  cannot express a combinator returning a different instantiation's `Result`;
  use `And_Then` plus a fresh `Ok` to convert.
* There is no `Result`-of-`Result` flattening, `Option` bridging, or
  `?`-style propagation operator: Ada has no expression-level early return
  that would make `?` read well. Use `And_Then` chains.
* Named callback types are not exported (see "Main types").
* Inline storage cannot be used with controlled error types that own
  resources; use the default heap storage for those. A task- or
  protected-containing error type is limited, so it is rejected at
  instantiation in either strategy.

# License

Licensed under either of

- MIT License — see [LICENSE](./LICENSE)
- Apache License, Version 2.0 — see [LICENSE-APACHE](./LICENSE-APACHE)

at your option.
