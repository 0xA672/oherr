with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Finalization;
with Ada.Text_IO;
with Test_Instances;

--  Self-contained test driver: exits with status 1 if any check fails.
--  No external test framework, so `alr test` works offline.

procedure Oherr_Tests is

   use Ada.Text_IO;
   use Test_Instances;
   use Test_Instances.Test_Result;

   Failures : Natural := 0;
   Checks   : Natural := 0;

   procedure Check (Condition : Boolean; What : String) is
   begin
      Checks := Checks + 1;
      if not Condition then
         Failures := Failures + 1;
         Put_Line ("FAIL: " & What);
      end if;
   end Check;

   procedure Check_Unwrap_Raises (R : Result; What : String) is
   begin
      declare
         V : constant Integer := Unwrap (R);
         pragma Unreferenced (V);
      begin
         Check (False, What & " (no exception raised)");
      end;
   exception
      when Unwrap_Error =>
         Check (True, What);
   end Check_Unwrap_Raises;

   procedure Check_Invalid_Result (R : Result; What : String) is
   begin
      declare
         V : constant String := Unwrap_Err (R);
         pragma Unreferenced (V);
      begin
         Check (False, What & " (no exception raised)");
      end;
   exception
      when Invalid_Result =>
         Check (True, What);
   end Check_Invalid_Result;

   protected Task_Probe is
      procedure Set (Passed : Boolean);
      function Passed return Boolean;
   private
      Value : Boolean := False;
   end Task_Probe;

   protected body Task_Probe is
      procedure Set (Passed : Boolean) is
      begin
         Value := Passed;
      end Set;

      function Passed return Boolean is
      begin
         return Value;
      end Passed;
   end Task_Probe;

   -------------------
   --  Test callbacks
   -------------------
   --  Declared at this level; the library-level instantiations in
   --  Test_Instances make these statically deeper than the access types,
   --  which is only legal because the formal parameters are anonymous.

   Never_Calls : Natural := 0;

   function Double (N : Integer) return Integer is (N * 2);

   function Reject_Odd (N : Integer) return Result is
     (if N mod 2 = 0 then Ok (N) else Err ("odd"));

   function Always_Bang (S : String) return String is (S & "!");

   function Is_Big (N : Integer) return Boolean is (N > 100);

   function Is_Long (S : String) return Boolean is (S'Length > 3);

   function Bad return Integer is
   begin
      Check (False, "lazy default must not be evaluated when R is Ok");
      return 0;
   end Bad;

   function Default_Value return Integer is (9);

   function Default_Result return Result is (Ok (2));

   function Never_Result return Result is
   begin
      Never_Calls := Never_Calls + 1;
      return Ok (0);
   end Never_Result;

   ------------
   --  Basics
   ------------

   procedure Test_Constructors is
   begin
      Check (Is_Ok (Ok (1)), "Is_Ok on Ok");
      Check (not Is_Err (Ok (1)), "Is_Err is False on Ok");
      Check (Unwrap (Ok (7)) = 7, "Unwrap returns the success value");

      Check (Is_Err (Err ("boom")), "Is_Err on Err");
      Check (not Is_Ok (Err ("boom")), "Is_Ok is False on Err");
      Check (Unwrap_Err (Err ("boom")) = "boom", "Unwrap_Err returns the error");
   end Test_Constructors;

   procedure Test_Extracting is
   begin
      Check_Unwrap_Raises (Err ("boom"), "Unwrap on Err raises Unwrap_Error");

      Check (Unwrap_Or (Ok (3), 9) = 3, "Unwrap_Or takes the Ok value");
      Check (Unwrap_Or (Err ("x"), 9) = 9, "Unwrap_Or takes the default on Err");

      Check (Unwrap_Or_Else (Ok (3), Bad'Access) = 3,
             "Unwrap_Or_Else takes the Ok value");
      Check (Unwrap_Or_Else (Err ("x"), Default_Value'Access) = 9,
             "Unwrap_Or_Else calls the lazy default on Err");
   end Test_Extracting;

   ---------------------------------------------
   --  Uninitialized state (review finding C2)
   ---------------------------------------------

   procedure Test_Default_State is
      Unset : Result;
   begin
      Check (not Is_Ok (Unset), "uninitialized Result is not Ok");
      Check (Is_Err (Unset), "uninitialized Result is Err");
      Check_Unwrap_Raises (Unset, "Unwrap on uninitialized raises");
      Check_Invalid_Result (Unset,
                            "Unwrap_Err on uninitialized raises Invalid_Result");

      begin
         declare
            procedure Ok_H (V : Integer) is
               pragma Unreferenced (V);
            begin
               Check (False, "Ok_Handler must not run for uninitialized");
            end Ok_H;

            procedure Err_H (E : String) is
               pragma Unreferenced (E);
            begin
               Check (False, "Err_Handler must not run for uninitialized");
            end Err_H;
         begin
            Match (Unset, Ok_H'Access, Err_H'Access);
            Check (False, "Match on uninitialized (no exception)");
         end;
      exception
         when Invalid_Result =>
            Check (True, "Match on uninitialized raises Invalid_Result");
      end;
   end Test_Default_State;

   ------------
   --  Equality
   ------------

   procedure Test_Equality is
   begin
      Check (Ok (1) = Ok (1), "Ok = Ok with equal values");
      Check (Ok (1) /= Ok (2), "Ok /= Ok with different values");
      Check (Err ("a") = Err ("a"), "Err = Err with equal errors");
      Check (Err ("a") /= Err ("b"), "Err /= Err with different errors");
      Check (Ok (1) /= Err ("a"), "Ok /= Err");

      declare
         A : Result;
         B : Result;
      begin
         Check (A = B, "two uninitialized Results are equal");
         Check (A /= Err ("x"), "uninitialized /= Err");
         Check (Ok (1) /= A, "Ok /= uninitialized");
      end;
   end Test_Equality;

   --------------
   --  Callbacks
   --------------

   procedure Test_Combinators is
      Calls : Natural := 0;

      function Counted_Map (N : Integer) return Integer is
      begin
         Calls := Calls + 1;
         return N + 1;
      end Counted_Map;
   begin
      Check (Map (Ok (3), Double'Access) = Ok (6), "Map applies F on Ok");
      Check (Map (Err ("x"), Double'Access) = Err ("x"), "Map propagates Err");

      Check (Map_Err (Ok (3), Always_Bang'Access) = Ok (3),
             "Map_Err propagates Ok");
      Check (Map_Err (Err ("x"), Always_Bang'Access) = Err ("x!"),
             "Map_Err applies F on Err");

      Check (And_Then (Ok (4), Reject_Odd'Access) = Ok (4),
             "And_Then on Ok returns F's value");
      Check (And_Then (Ok (5), Reject_Odd'Access) = Err ("odd"),
             "And_Then on Ok returns F's error");
      Check (And_Then (Err ("x"), Reject_Odd'Access) = Err ("x"),
             "And_Then short-circuits on Err");

      --  A long chain must stop doing work at the first Err.
      Calls := 0;
      declare
         R : Result := Ok (0);
      begin
         R := Map (R, Counted_Map'Access);      --  Ok (1), Calls = 1
         R := And_Then (R, Reject_Odd'Access);  --  Err ("odd")
         R := Map (R, Counted_Map'Access);      --  not called
         R := Map (R, Counted_Map'Access);      --  not called
         Check (Calls = 1, "chained Map only runs while Ok");
         Check (R = Err ("odd"), "chain stops at the first Err");
      end;

      Check (Or_Else (Ok (1), Ok (2)) = Ok (1), "Or_Else keeps Ok");
      Check (Or_Else (Err ("x"), Ok (2)) = Ok (2), "Or_Else takes default on Err");
      Check (Or_Else_Lazy (Err ("x"), Default_Result'Access) = Ok (2),
             "Or_Else_Lazy calls the default on Err");
      Check (Or_Else_Lazy (Ok (1), Never_Result'Access) = Ok (1),
             "Or_Else_Lazy keeps Ok");
      Check (Never_Calls = 0, "Or_Else_Lazy does not call its default on Ok");

      Check (Is_Ok_And (Ok (200), Is_Big'Access), "Is_Ok_And true case");
      Check (not Is_Ok_And (Ok (1), Is_Big'Access), "Is_Ok_And false predicate");
      Check (not Is_Ok_And (Err ("x"), Is_Big'Access), "Is_Ok_And on Err");
      Check (Is_Err_And (Err ("long"), Is_Long'Access), "Is_Err_And true case");
      Check (not Is_Err_And (Err ("ab"), Is_Long'Access),
             "Is_Err_And false predicate");
      Check (not Is_Err_And (Ok (1), Is_Long'Access), "Is_Err_And on Ok");
   end Test_Combinators;

   procedure Test_Match is
      Seen_Ok  : Boolean := False;
      Seen_Err : Boolean := False;

      procedure On_Ok (V : Integer) is
      begin
         Seen_Ok := True;
         Check (V = 5, "Match passes the value to Ok_Handler");
      end On_Ok;

      procedure On_Err (E : String) is
      begin
         Seen_Err := True;
         Check (E = "bad", "Match passes the error to Err_Handler");
      end On_Err;
   begin
      Match (Ok (5), On_Ok'Access, On_Err'Access);
      Check (Seen_Ok and not Seen_Err, "Match dispatches to Ok_Handler");

      Seen_Ok := False;
      Match (Err ("bad"), On_Ok'Access, On_Err'Access);
      Check (Seen_Err and not Seen_Ok, "Match dispatches to Err_Handler");
   end Test_Match;

   ----------------------------
   --  Messages and propagation
   ----------------------------

   procedure Test_Expect is
   begin
      Check (Expect (Ok (4), "must be ok") = 4, "Expect returns the value");
      Check (Expect_Err (Err ("e"), "must be err") = "e",
             "Expect_Err returns the error");

      begin
         declare
            V : constant Integer := Expect (Err ("x"), "custom message");
            pragma Unreferenced (V);
         begin
            Check (False, "Expect on Err (no exception)");
         end;
      exception
         when E : Unwrap_Error =>
            Check (Ada.Exceptions.Exception_Message (E) = "custom message",
                   "Expect propagates its message");
      end;

      begin
         declare
            V : constant Integer := Unwrap (Err ("x"));
            pragma Unreferenced (V);
         begin
            Check (False, "Unwrap on Err (no exception)");
         end;
      exception
         when E : Unwrap_Error =>
            Check (Ada.Exceptions.Exception_Message (E) /= "",
                   "Unwrap_Error carries a message");
      end;

      begin
         declare
            V : constant String := Expect_Err (Ok (1), "wanted an error");
            pragma Unreferenced (V);
         begin
            Check (False, "Expect_Err on Ok (no exception)");
         end;
      exception
         when Unwrap_Error =>
            Check (True, "Expect_Err on Ok raises Unwrap_Error");
      end;
   end Test_Expect;

   procedure Test_Callback_Exceptions is
   begin
      begin
         declare
            function Boom (V : Integer) return Integer is
               pragma Unreferenced (V);
            begin
               raise Program_Error with "from callback";
               return 0;  --  Unreachable; GNAT still wants a return.
            end Boom;
            R : constant Result := Map (Ok (1), Boom'Access);
            pragma Unreferenced (R);
         begin
            Check (False, "callback exception (not propagated)");
         end;
      exception
         when Program_Error =>
            Check (True, "exceptions from callbacks propagate unchanged");
      end;
   end Test_Callback_Exceptions;

   --------------------------------------------
   --  Instances and accessibility (finding C1)
   --------------------------------------------

   procedure Test_Per_Instance_Exceptions is
      Got_Other : Boolean := False;
   begin
      begin
         declare
            V : constant Integer :=
              Other_Result.Unwrap (Other_Result.Err ("nope"));
            pragma Unreferenced (V);
         begin
            Check (False, "Other_Result.Unwrap (no exception)");
         end;
      exception
         when Other_Result.Unwrap_Error =>
            Got_Other := True;
         when Test_Result.Unwrap_Error =>
            Check (False, "wrong instance's Unwrap_Error was raised");
      end;

      Check (Got_Other, "each instantiation has its own exception");
   end Test_Per_Instance_Exceptions;

   procedure Test_Local_Callbacks is
      --  Library-level instantiation plus callbacks nested two levels deep.
      procedure Deeper is
         function Local_Double (N : Integer) return Integer is (N * 2);

         function Local_Even (N : Integer) return Result is
           (if N mod 2 = 0 then Ok (N) else Err ("odd"));

         R : Result := Ok (21);
      begin
         R := And_Then (Map (R, Local_Double'Access), Local_Even'Access);
         Check (Unwrap (R) = 42, "local callbacks are legal at any depth");
      end Deeper;
   begin
      Deeper;
   end Test_Local_Callbacks;

   --------------------------
   --  Payloads and copying
   --------------------------

   procedure Test_Large_Payload is
      Big : constant String (1 .. 4096) := (others => 'x');
   begin
      Check (Unwrap_Err (Err (Big)) = Big, "large indefinite error round-trips");
      Check (Err (Big) = Err (Big), "large error equality");
      Check (Err (Big) /= Err ("small"), "large vs small error inequality");
   end Test_Large_Payload;

   procedure Test_Controlled_Copies is
      Base_Finalized : constant Natural := Finalized;
   begin
      declare
         R  : constant Tracked_Result.Result :=
           Tracked_Result.Err
             ((Ada.Finalization.Controlled with Value => 42, Id => 0));
         Before_Copy : constant Natural := Adjusted;
         R2 : constant Tracked_Result.Result := R;
      begin
         Check (Adjusted = Before_Copy,
                "copying an Err does not copy its payload");
         Check (Tracked_Result.Unwrap_Err (R2).Value = 42,
                "controlled error survives a copy");
         Check (Tracked_Result."=" (R, R2), "copied Result compares equal");
      end;

      Check (Finalized >= Adjusted,
             "every adjusted payload is finalized (no leak, no double free)");
      Check (Finalized > Base_Finalized, "controlled payloads are finalized");
   end Test_Controlled_Copies;

   ----------------------------------------------
   --  Heap storage: allocations and sharing (P2)
   ----------------------------------------------

   procedure Test_Heap_Storage is
   begin
      declare
         Before : constant Natural := Payloads_Created;
         R      : constant Result := Err ("boom");
      begin
         Check (Payloads_Created = Before + 1,
                "Err allocates exactly one payload");
         Check (not Payload_Is_Inline (R),
                "the default instantiation stores errors on the heap");

         declare
            K  : constant Natural := Payloads_Created;
            R2 : constant Result := R;
            R3 : constant Result := R;
            pragma Unreferenced (R2, R3);
         begin
            Check (Payloads_Created = K,
                   "copying an Err allocates nothing");
            Check (Unwrap_Err (R) = "boom",
                   "the payload survives sharing");
         end;
      end;

      declare
         Before : constant Natural := Payloads_Created;
         R      : constant Result := Ok (5);
         pragma Unreferenced (R);
      begin
         Check (Payloads_Created = Before, "Ok allocates nothing");
      end;

      declare
         Before : constant Natural := Payloads_Created;
         R      : constant Result := Err ("keep");
      begin
         declare
            Mapped : constant Result := Map (R, Double'Access);
            pragma Unreferenced (Mapped);
         begin
            Check (Payloads_Created = Before + 1,
                   "Map on Err allocates nothing (propagation only)");
         end;
      end;
   end Test_Heap_Storage;

   -----------------------------------------------
   --  Inline storage: no allocation, or spill (P2)
   -----------------------------------------------

   procedure Test_Inline_Storage is
      Before : constant Natural := Inline_Result.Payloads_Created;
      R      : constant Inline_Result.Result := Inline_Result.Err ("boom");
   begin
      Check (Inline_Result.Payload_Is_Inline (R),
             "a small error is stored inside the Result");
      Check (Inline_Result.Payloads_Created = Before,
             "an inline Err allocates nothing");
      Check (Inline_Result.Unwrap_Err (R) = "boom",
             "an inline error round-trips through 'Output/'Input");
      Check (Inline_Result."=" (Inline_Result.Err ("boom"), R),
             "inline errors compare equal");
      Check (not Inline_Result."=" (Inline_Result.Err ("bam"), R),
             "different inline errors differ");

      declare
         Copy : constant Inline_Result.Result := R;
      begin
         Check (Inline_Result.Unwrap_Err (Copy) = "boom",
                "an inline payload survives a copy");
      end;

      Check (Inline_Result.Unwrap_Err
               (Inline_Result.Map_Err (R, Always_Bang'Access)) = "boom!",
             "Map_Err works on an inline error");
      Check (Inline_Result.Unwrap (Inline_Result.Ok (3)) = 3,
             "Ok works in the inline instantiation");
   end Test_Inline_Storage;

   procedure Test_Inline_Spill is
      Big    : constant String (1 .. 4096) := (others => 'y');
      Before : constant Natural := Inline_Result.Payloads_Created;
      R      : constant Inline_Result.Result := Inline_Result.Err (Big);
   begin
      Check (not Inline_Result.Payload_Is_Inline (R),
             "an oversized error spills to the heap");
      Check (Inline_Result.Payloads_Created = Before + 1,
             "a spilled Err allocates exactly one payload");
      Check (Inline_Result.Unwrap_Err (R) = Big,
             "a spilled error round-trips");
      Check (Inline_Result."=" (R, Inline_Result.Err (Big)),
             "spilled errors compare equal");
   end Test_Inline_Spill;

   ---------------------------
   --  Cross-task value semantics
   ---------------------------

   procedure Test_Cross_Task is
      Shared : constant Result := Err ("shared payload");
   begin
      declare
         task Reader;
         task body Reader is
            Local : constant Result := Shared;
         begin
            Task_Probe.Set (Unwrap_Err (Local) = "shared payload");
         end Reader;
      begin
         null;
      end;

      Check (Task_Probe.Passed,
             "an error payload copied into a task is readable there");
      Check (Unwrap_Err (Shared) = "shared payload",
             "the original payload survives the task's copy");
   end Test_Cross_Task;

   -------------------------------------------------
   --  Documented edge cases (round-1 review gaps)
   -------------------------------------------------

   procedure Test_Unwrap_Err_On_Ok is
   begin
      begin
         declare
            V : constant String := Unwrap_Err (Ok (1));
            pragma Unreferenced (V);
         begin
            Check (False, "Unwrap_Err on Ok (no exception)");
         end;
      exception
         when Unwrap_Error =>
            Check (True, "Unwrap_Err on Ok raises Unwrap_Error");
      end;
   end Test_Unwrap_Err_On_Ok;

   procedure Test_Absent_Propagation is
      Unset : Result;
   begin
      Check (not Payload_Is_Inline (Unset),
             "an uninitialized Result has no inline payload");
      Check (not Payload_Is_Inline (Ok (1)),
             "an Ok Result has no inline payload");
      Check (not Is_Ok_And (Unset, Is_Big'Access),
             "Is_Ok_And is False on the absent state");

      Check (Map (Unset, Double'Access) = Unset,
             "Map propagates the absent state");
      Check (And_Then (Unset, Reject_Odd'Access) = Unset,
             "And_Then propagates the absent state");
      Check (Or_Else (Unset, Ok (7)) = Ok (7),
             "Or_Else takes the default on the absent state");
      Check (Or_Else_Lazy (Unset, Default_Result'Access) = Ok (2),
             "Or_Else_Lazy takes the default on the absent state");

      begin
         declare
            M : constant Result := Map_Err (Unset, Always_Bang'Access);
            pragma Unreferenced (M);
         begin
            Check (False, "Map_Err on uninitialized (no exception)");
         end;
      exception
         when Invalid_Result =>
            Check (True, "Map_Err on uninitialized raises Invalid_Result");
      end;

      begin
         Check (Is_Err_And (Unset, Is_Long'Access),
                "Is_Err_And on uninitialized (no exception)");
      exception
         when Invalid_Result =>
            Check (True, "Is_Err_And on uninitialized raises Invalid_Result");
      end;
   end Test_Absent_Propagation;

   procedure Test_Per_Instance_Invalid_Result is
      Got_Other : Boolean := False;
      Unset     : Other_Result.Result;
   begin
      begin
         declare
            V : constant String := Other_Result.Unwrap_Err (Unset);
            pragma Unreferenced (V);
         begin
            Check (False, "Other_Result.Unwrap_Err on uninitialized (none)");
         end;
      exception
         when Other_Result.Invalid_Result =>
            Got_Other := True;
         when Test_Result.Invalid_Result =>
            Check (False, "wrong instance's Invalid_Result was raised");
      end;

      Check (Got_Other, "each instantiation has its own Invalid_Result");
   end Test_Per_Instance_Invalid_Result;

   procedure Test_Equality_Is_Always_Value_Based is
      R  : constant Never_Equal_Result.Result := Never_Equal_Result.Err (1);
      R2 : constant Never_Equal_Result.Result := R;
   begin
      --  R and R2 share one payload object.  Equality must still ask the
      --  generic "=", which here never reports equality.
      Check (not Never_Equal_Result."=" (R, R2),
             "a shared payload still goes through the generic ""=""");
   end Test_Equality_Is_Always_Value_Based;

   procedure Test_Inline_Exact_Capacity is
      R : constant Exact_Result.Result := Exact_Result.Err (1234);
   begin
      Check (Exact_Result.Payload_Is_Inline (R),
             "an image exactly as wide as the capacity stays inline");
      Check (Exact_Result.Unwrap_Err (R) = 1234,
             "an exactly-capacity image round-trips");
   end Test_Inline_Exact_Capacity;

   procedure Test_Zero_Byte_Image is
      R : constant Nothing_Result.Result :=
        Nothing_Result.Err (Nothing'(null record));
   begin
      Check (Nothing_Result.Payload_Is_Inline (R),
             "an error whose 'Output writes nothing is inline");
      Check (Nothing_Result.Is_Err (R),
             "a zero-byte image is still an error");
      Check (Nothing_Result."=" (R, Nothing_Result.Err (Nothing'(null record))),
             "zero-byte-image errors compare equal");

      declare
         First_Read  : constant Nothing := Nothing_Result.Unwrap_Err (R);
         Second_Read : constant Nothing := Nothing_Result.Unwrap_Err (R);
      begin
         Check (First_Read = Second_Read,
                "a zero-byte image reads back consistently, twice");
      end;
   end Test_Zero_Byte_Image;

   procedure Test_Payload_Release is
      Before_Created  : constant Natural := Payloads_Created;
      Before_Released : constant Natural := Payloads_Released;
   begin
      declare
         R  : constant Result := Err ("payload");
         R2 : constant Result := R;
      begin
         Check (Payloads_Created = Before_Created + 1,
                "one payload object created for two Results");
         Check (Payloads_Released = Before_Released,
                "the payload stays alive while any Result refers to it");
         Check (Unwrap_Err (R) = "payload",
                "the payload is readable through the original");
         Check (Unwrap_Err (R2) = "payload",
                "the payload is readable through the copy");
      end;

      --  This is the assertion the controlled-element counters cannot make:
      --  the payload is released exactly once, when the last reference dies.
      --  A Finalize that released unconditionally would report +2 here.
      Check (Payloads_Released = Before_Released + 1,
             "the last reference releases the payload exactly once");
   end Test_Payload_Release;

   procedure Test_Expect_Err is
   begin
      --  The Expect forms explain a failure with the caller's message, so an
      --  uninitialized Result must raise Unwrap_Error with that message, not
      --  Invalid_Result (which is what the plain Unwrap_Err raises).
      begin
         declare
            Unset : Result;
            V : constant String := Expect_Err (Unset, "wanted an error");
            pragma Unreferenced (V);
         begin
            Check (False, "Expect_Err on uninitialized (no exception)");
         end;
      exception
         when E : Unwrap_Error =>
            Check (Ada.Exceptions.Exception_Message (E) = "wanted an error",
                   "Expect_Err on uninitialized raises Unwrap_Error with the message");
         when Invalid_Result =>
            Check (False, "Expect_Err on uninitialized raised Invalid_Result");
      end;
   end Test_Expect_Err;

   procedure Test_Payload_Rollback is
      Before_Created  : constant Natural := Fragile_Result.Payloads_Created;
      Before_Released : constant Natural := Fragile_Result.Payloads_Released;
      Got_Boom        : Boolean := False;
   begin
      --  Arm the controlled payload so its Adjust raises while Err is copying
      --  it onto the heap: the control block must be rolled back.
      Fragile_Armed := True;
      begin
         declare
            R : constant Fragile_Result.Result :=
              Fragile_Result.Err
                ((Ada.Finalization.Controlled with Value => 1));
            pragma Unreferenced (R);
         begin
            Check (False, "Err with a raising Adjust (no exception)");
         end;
      exception
         when Fragile_Boom =>
            Got_Boom := True;
      end;
      Fragile_Armed := False;

      Check (Got_Boom, "an exception during payload allocation propagates");
      Check (Fragile_Result.Payloads_Created = Before_Created,
             "a failed Err counts no payload");
      Check (Fragile_Result.Payloads_Released = Before_Released,
             "a failed Err leaves nothing to release");

      --  The instantiation is still usable afterwards.
      Check (Fragile_Result.Unwrap_Err
               (Fragile_Result.Err
                  ((Ada.Finalization.Controlled with Value => 2))).Value = 2,
             "the instantiation still works after a failed allocation");
   end Test_Payload_Rollback;

begin
   Test_Constructors;
   Test_Extracting;
   Test_Default_State;
   Test_Equality;
   Test_Combinators;
   Test_Match;
   Test_Expect;
   Test_Callback_Exceptions;
   Test_Per_Instance_Exceptions;
   Test_Local_Callbacks;
   Test_Large_Payload;
   Test_Controlled_Copies;
   Test_Heap_Storage;
   Test_Inline_Storage;
   Test_Inline_Spill;
   Test_Cross_Task;
   Test_Unwrap_Err_On_Ok;
   Test_Absent_Propagation;
   Test_Per_Instance_Invalid_Result;
   Test_Equality_Is_Always_Value_Based;
   Test_Inline_Exact_Capacity;
   Test_Zero_Byte_Image;
   Test_Payload_Release;
   Test_Expect_Err;
   Test_Payload_Rollback;

   --  Whole-run leak check: every payload this instantiation created must
   --  have been released by now, since no Result outlives the test below.
   Check (Payloads_Created = Payloads_Released,
          "every payload created by the run was released");

   Put_Line ("Checks:" & Natural'Image (Checks)
             & "  Failures:" & Natural'Image (Failures));

   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Put_Line ("OK");
   end if;
end Oherr_Tests;