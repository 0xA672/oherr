with Ada.Unchecked_Deallocation;

--  Ada.Streams is already withed by the spec.
package body Oherr.Result is

   use Ada.Streams;
   use type System.Atomic_Counters.Atomic_Unsigned;

   -----------------
   --  Error storage
   -----------------

   procedure Free_Element is
     new Ada.Unchecked_Deallocation (Error_Type, Element_Access);

   procedure Free_Block is
     new Ada.Unchecked_Deallocation (Block, Block_Access);

   --  Diagnostics.  Both are atomic: Err can be called concurrently from
   --  several tasks even though a single Result object cannot.  They wrap
   --  modulo 2**31, so callers use them as deltas.
   Allocated : aliased System.Atomic_Counters.Atomic_Unsigned := 0;
   Released  : aliased System.Atomic_Counters.Atomic_Unsigned := 0;

   Half : constant System.Atomic_Counters.Atomic_Unsigned := 2 ** 31;

   function To_Payload (E : Error_Type) return Payload is
      Ref : Block_Access := new Block;
   begin
      begin
         --  The qualified expression is what lets an indefinite Error_Type
         --  (e.g. String) be allocated with its own bounds.
         Ref.Value := new Error_Type'(E);
      exception
         when others =>
            --  Without this, a failing element allocation or a failing
            --  Adjust during the copy would leak the control block.
            Free_Block (Ref);
            Ref := null;
            raise;
      end;

      System.Atomic_Counters.Increment (Allocated);

      return (Ada.Finalization.Controlled with Ref => Ref);
   end To_Payload;

   overriding procedure Adjust (P : in out Payload) is
   begin
      if P.Ref /= null then
         System.Atomic_Counters.Increment (P.Ref.Count);
      end if;
   end Adjust;

   overriding procedure Finalize (P : in out Payload) is
   begin
      --  Decrement returns True when the count reaches zero, i.e. when this
      --  is the last reference.  Freeing here keeps the element alive for as
      --  long as any copy refers to it.
      if P.Ref /= null
        and then System.Atomic_Counters.Decrement (P.Ref.Count)
      then
         Free_Element (P.Ref.Value);
         Free_Block (P.Ref);
         P.Ref := null;
         System.Atomic_Counters.Increment (Released);
      end if;
   end Finalize;

   function Element (P : Payload) return Error_Type is
   begin
      if P.Ref = null then
         raise Constraint_Error with "Oherr: absent payload";
      end if;

      return P.Ref.Value.all;
   end Element;

   -----------------------
   --  Inline serialization
   -----------------------
   --  Inline storage keeps the 'Output image of the error in a fixed buffer.
   --  'Output/'Input is the only generic way to relocate an arbitrary
   --  (possibly indefinite) value; that is also why inline storage carries
   --  the value-semantics caveat documented on the generic.

   type Write_Stream (Capacity : Stream_Element_Count := Max_Inline_Error_Size)
   is new Root_Stream_Type with
   record
      Count : Stream_Element_Offset := 0;
      Over  : Boolean := False;
      Buf   : Stream_Element_Array (1 .. Capacity);
   end record;

   overriding procedure Write
     (S : in out Write_Stream; Item : Stream_Element_Array);

   overriding procedure Read
     (S    : in out Write_Stream;
      Item : out Stream_Element_Array;
      Last : out Stream_Element_Offset);

   overriding procedure Write
     (S : in out Write_Stream; Item : Stream_Element_Array)
   is
      First : constant Stream_Element_Offset := S.Count + 1;
      Last  : constant Stream_Element_Offset := S.Count + Item'Length;
   begin
      if Last > S.Buf'Last then
         --  Too big for the buffer: the caller falls back to the heap.  The
         --  partial image is discarded, so a corrupt buffer is harmless.
         S.Over := True;
         return;
      end if;

      S.Buf (First .. Last) := Item;
      S.Count := Last;
   end Write;

   overriding procedure Read
     (S    : in out Write_Stream;
      Item : out Stream_Element_Array;
      Last : out Stream_Element_Offset)
   is
      pragma Unreferenced (S, Item, Last);
   begin
      raise Program_Error with "Oherr: the capture stream is write-only";
   end Read;

   type Read_Stream (Length : Stream_Element_Offset := 0)
   is new Root_Stream_Type with
   record
      Pos : Stream_Element_Offset := 0;
      Buf : Stream_Element_Array (1 .. Length);
   end record;

   overriding procedure Write
     (S : in out Read_Stream; Item : Stream_Element_Array);

   overriding procedure Read
     (S    : in out Read_Stream;
      Item : out Stream_Element_Array;
      Last : out Stream_Element_Offset);

   overriding procedure Write
     (S : in out Read_Stream; Item : Stream_Element_Array)
   is
      pragma Unreferenced (S, Item);
   begin
      raise Program_Error with "Oherr: the payload stream is read-only";
   end Write;

   overriding procedure Read
     (S    : in out Read_Stream;
      Item : out Stream_Element_Array;
      Last : out Stream_Element_Offset)
   is
      --  RM 13.13.1(8): a stream Read must transfer items up to the end of
      --  the stream and report the short count, not signal an error.  An
      --  Error_Type whose 'Input reads to the end of the stream therefore
      --  works instead of getting an undocumented Program_Error.
      Available : constant Stream_Element_Offset :=
        Stream_Element_Offset'Max (0, S.Length - S.Pos);
      Count     : constant Stream_Element_Offset :=
        Stream_Element_Offset'Min (Item'Length, Available);
   begin
      if Count = 0 then
         Last := Item'First - 1;
         return;
      end if;

      Item (Item'First .. Item'First + Count - 1) :=
        S.Buf (S.Pos + 1 .. S.Pos + Count);
      Last := Item'First + Count - 1;
      S.Pos := S.Pos + Count;
   end Read;

   ----------------
   --  Constructors
   ----------------

   function Ok (Value : Success_Type) return Result is
   begin
      return (Success => True, Site => Absent, Value => Value);
   end Ok;

   function Err (Error : Error_Type) return Result is
   begin
      if Max_Inline_Error_Size = 0 then
         return (Success => False,
                 Site    => Spilled,
                 Heap    => To_Payload (Error));
      end if;

      declare
         Capture : aliased Write_Stream;
      begin
         --  'Output, not 'Write: for an indefinite type 'Write omits the
         --  bounds (they come from the object's current subtype), while
         --  'Input always expects them.  Only 'Output/'Input is a
         --  round-trip pair.
         Error_Type'Output (Capture'Access, Error);

         if not Capture.Over then
            return (Success => False,
                    Site    => In_Line,
                    Length  => Capture.Count,
                    Data    => Capture.Buf);
         end if;
      end;

      return (Success => False,
              Site    => Spilled,
              Heap    => To_Payload (Error));
   end Err;

   -------------
   --  Payload
   -------------

   function Has_Payload (R : Result) return Boolean is (R.Site /= Absent);

   function Error_Of (R : Result) return Error_Type is
   begin
      case R.Site is
         when Absent =>
            raise Invalid_Result with
              "Oherr: Result holds no error value (it was never initialized)";

         when Spilled =>
            return Element (R.Heap);

         when In_Line =>
            declare
               Source : aliased Read_Stream (R.Length);
            begin
               Source.Buf := R.Data (1 .. R.Length);
               return Error_Type'Input (Source'Access);
            end;
      end case;
   end Error_Of;

   ----------------
   --  Predicates
   ----------------

   function Is_Ok (R : Result) return Boolean is (R.Success);

   function Is_Err (R : Result) return Boolean is (not R.Success);

   function Is_Ok_And
     (R    : Result;
      Pred : not null access function (Value : Success_Type) return Boolean)
      return Boolean
   is
   begin
      if not R.Success then
         return False;
      end if;

      return Pred (R.Value);
   end Is_Ok_And;

   function Is_Err_And
     (R    : Result;
      Pred : not null access function (Error : Error_Type) return Boolean)
      return Boolean
   is
   begin
      if R.Success then
         return False;
      end if;

      return Pred (Error_Of (R));
   end Is_Err_And;

   ----------------
   --  Extracting
   ----------------

   function Unwrap (R : Result) return Success_Type is
   begin
      if R.Success then
         return R.Value;
      elsif not Has_Payload (R) then
         raise Unwrap_Error with "Unwrap called on an uninitialized Result";
      else
         raise Unwrap_Error with "Unwrap called on an Err result";
      end if;
   end Unwrap;

   function Unwrap_Or (R : Result; Default : Success_Type) return Success_Type
   is
   begin
      if R.Success then
         return R.Value;
      else
         return Default;
      end if;
   end Unwrap_Or;

   function Unwrap_Or_Else
     (R : Result; Default : not null access function return Success_Type)
      return Success_Type
   is
   begin
      if R.Success then
         return R.Value;
      else
         return Default.all;
      end if;
   end Unwrap_Or_Else;

   function Unwrap_Err (R : Result) return Error_Type is
   begin
      if R.Success then
         raise Unwrap_Error with "Unwrap_Err called on an Ok result";
      end if;

      return Error_Of (R);
   end Unwrap_Err;

   function Expect (R : Result; Message : String) return Success_Type is
   begin
      if R.Success then
         return R.Value;
      end if;

      raise Unwrap_Error with Message;
   end Expect;

   function Expect_Err (R : Result; Message : String) return Error_Type is
   begin
      --  Symmetric with Expect: the Expect forms exist to explain a failure,
      --  so whenever there is no error to hand back -- an Ok result or an
      --  uninitialized one -- the caller's Message is what the reader sees,
      --  as Unwrap_Error.  The plain extractors are the ones that signal
      --  Invalid_Result for the uninitialized state.
      if R.Success or else not Has_Payload (R) then
         raise Unwrap_Error with Message;
      end if;

      return Error_Of (R);
   end Expect_Err;

   ---------------
   --  Combinators
   ---------------

   function Map
     (R : Result;
      F : not null access function (Value : Success_Type) return Success_Type)
      return Result
   is
   begin
      if R.Success then
         return Ok (F (R.Value));
      else
         return R;
      end if;
   end Map;

   function Map_Err
     (R : Result;
      F : not null access function (Error : Error_Type) return Error_Type)
      return Result
   is
   begin
      if R.Success then
         return R;
      else
         return Err (F (Error_Of (R)));
      end if;
   end Map_Err;

   function And_Then
     (R : Result;
      F : not null access function (Value : Success_Type) return Result)
      return Result
   is
   begin
      if R.Success then
         return F (R.Value);
      else
         return R;
      end if;
   end And_Then;

   function Or_Else (R : Result; Default : Result) return Result is
   begin
      if R.Success then
         return R;
      else
         return Default;
      end if;
   end Or_Else;

   function Or_Else_Lazy
     (R : Result; F : not null access function return Result) return Result
   is
   begin
      if R.Success then
         return R;
      else
         return F.all;
      end if;
   end Or_Else_Lazy;

   procedure Match
     (R           : Result;
      Ok_Handler  : not null access procedure (Value : Success_Type);
      Err_Handler : not null access procedure (Error : Error_Type))
   is
   begin
      if R.Success then
         Ok_Handler (R.Value);
      else
         Err_Handler (Error_Of (R));
      end if;
   end Match;

   ---------------
   --  Equality
   ---------------

   overriding function "=" (L, R : Result) return Boolean is
   begin
      if L.Success /= R.Success then
         return False;
      elsif L.Success then
         return L.Value = R.Value;
      elsif L.Site = Absent or else R.Site = Absent then
         return L.Site = R.Site;
      else
         --  Always compare through the generic "=".  Sharing one payload is
         --  not a licence to skip it: an "=" that is not reflexive (Float and
         --  NaN, for example) must still report inequality, and an "=" that
         --  distinguishes two structurally equal objects must still say so.
         return Error_Of (L) = Error_Of (R);
      end if;
   end "=";

   -----------------
   --  Diagnostics
   -----------------

   function Payloads_Created return Natural is
     (Natural (Allocated mod Half));

   function Payloads_Released return Natural is
     (Natural (Released mod Half));

   function Payload_Is_Inline (R : Result) return Boolean is
     (R.Site = In_Line);

end Oherr.Result;