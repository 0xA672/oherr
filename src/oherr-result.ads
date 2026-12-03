with Ada.Streams;
with Oherr.Refcounted;

--  A Rust-style Result type for Ada.
--
--  Contract notes (enforced by the compiler or by this documentation):
--    * Success_Type must be a definite type.  Ada cannot spell "definite
--      private", so an indefinite actual (e.g. String) is rejected when the
--      Value component is elaborated, not at the generic instantiation.
--    * Error_Type may be indefinite (e.g. String), but must be non-limited.
--    * Avoid task- or protected-containing error types.
--    * Callbacks are anonymous access-to-subprogram parameters, so local
--      subprograms (closures over the enclosing scope) are legal callers.
--    * Exceptions are per-instantiation: catch Instance.Unwrap_Error.
--    * Max_Inline_Error_Size = 0 (the default) keeps every error on the heap,
--      behind a reference count: one allocation per Err, none per copy.
--      A positive value stores errors up to that many stream elements
--      (bytes) inside the Result itself, and only spills larger ones to the
--      heap; such an Err does not allocate at all.  Inline storage serializes
--      through 'Output/'Input, so it is only sound for error types whose
--      stream attributes preserve value semantics: it is NOT for controlled
--      types that own resources, nor for types containing tasks.  The
--      default (heap) storage has no such restriction.
generic
   type Success_Type is private;
   type Error_Type (<>) is private;
   with function "=" (L, R : Success_Type) return Boolean is <>;
   with function "=" (L, R : Error_Type) return Boolean is <>;
   Max_Inline_Error_Size : Ada.Streams.Stream_Element_Count := 0;
package Oherr.Result is

   type Result is private;

   --  Raised by the extracting operations (Unwrap, Unwrap_Err, Expect,
   --  Expect_Err) when the requested variant is absent.
   Unwrap_Error : exception;

   --  Raised by operations that need the error payload when there is none,
   --  which can only happen for a Result that was never initialized (the
   --  Absent state).  Asking an Ok Result for its error raises Unwrap_Error.
   Invalid_Result : exception;

   ---------------
   --  Constructors
   ---------------

   function Ok (Value : Success_Type) return Result;
   function Err (Error : Error_Type) return Result;

   ---------------
   --  Predicates
   ---------------

   function Is_Ok (R : Result) return Boolean;
   function Is_Err (R : Result) return Boolean;

   function Is_Ok_And
     (R    : Result;
      Pred : not null access function (Value : Success_Type) return Boolean)
      return Boolean;

   function Is_Err_And
     (R    : Result;
      Pred : not null access function (Error : Error_Type) return Boolean)
      return Boolean;

   ---------------
   --  Extracting
   ---------------

   function Unwrap (R : Result) return Success_Type;
   function Unwrap_Or (R : Result; Default : Success_Type) return Success_Type;

   --  The default is produced lazily, only when R is an error.  This is the
   --  operation to use when building the default is expensive; Unwrap_Or's
   --  Default is evaluated eagerly at the call site.
   function Unwrap_Or_Else
     (R : Result; Default : not null access function return Success_Type)
      return Success_Type;

   function Unwrap_Err (R : Result) return Error_Type;

   function Expect (R : Result; Message : String) return Success_Type;
   function Expect_Err (R : Result; Message : String) return Error_Type;

   ---------------
   --  Combinators
   ---------------

   function Map
     (R : Result;
      F : not null access function (Value : Success_Type) return Success_Type)
      return Result;

   function Map_Err
     (R : Result;
      F : not null access function (Error : Error_Type) return Error_Type)
      return Result;

   function And_Then
     (R : Result;
      F : not null access function (Value : Success_Type) return Result)
      return Result;

   function Or_Else (R : Result; Default : Result) return Result;

   function Or_Else_Lazy
     (R : Result; F : not null access function return Result) return Result;

   procedure Match
     (R           : Result;
      Ok_Handler  : not null access procedure (Value : Success_Type);
      Err_Handler : not null access procedure (Error : Error_Type));

   --  Ok = Ok when the success values are equal; Err = Err when the error
   --  values are equal; Ok /= Err.  Two uninitialized Results are equal, and
   --  an uninitialized Result never equals an Err Result.  An error stored
   --  inline and the same error stored on the heap compare equal.
   overriding function "=" (L, R : Result) return Boolean;

   ----------------
   --  Diagnostics
   ----------------
   --  For tests and benchmarks only; not part of the value semantics.

   function Payloads_Created return Natural;
   --  Number of error payloads allocated on the heap by this instantiation.
   --  A heap payload costs two allocations: a control block and the element.

   function Payloads_Released return Natural;
   --  Number of error payloads freed again, i.e. payloads whose reference
   --  count reached zero.  Payloads_Created - Payloads_Released is the
   --  number still alive.

   function Payload_Is_Inline (R : Result) return Boolean;
   --  True when R is an error whose payload lives inside the Result.

   pragma Inline (Ok);
   pragma Inline (Is_Ok);
   pragma Inline (Is_Err);
   pragma Inline (Unwrap);
   pragma Inline (Unwrap_Or);
   pragma Inline ("=");

private

   package Payloads is new Oherr.Refcounted (Error_Type);

   type Storage_Site is (Absent, In_Line, Spilled);

   --  The discriminants default to the error variant on purpose: a Result
   --  that is never given a value must not look like a success.  Such an
   --  object is an error Result with no payload (Absent); the operations that
   --  need the payload raise Invalid_Result instead of reading a stale one.
   type Result (Success : Boolean := False;
                Site    : Storage_Site := Absent)
   is record
      case Success is
         when True  =>
            Value : Success_Type;
         when False =>
            case Site is
               when Absent  =>
                  null;
               when In_Line =>
                  Length : Ada.Streams.Stream_Element_Offset := 0;
                  Data   : Ada.Streams.Stream_Element_Array
                             (1 .. Max_Inline_Error_Size);
               when Spilled =>
                  Heap : Payloads.Payload;
            end case;
      end case;
   end record;

end Oherr.Result;