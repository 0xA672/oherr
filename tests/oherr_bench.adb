with Ada.Calendar;
with Ada.Text_IO;
with Oherr.Result;

--  Micro-benchmark for the two storage strategies.  Build with the test
--  project (it is a second main) and run:
--
--     gprbuild -P tests/oherr_tests.gpr -cargs -O2
--     ./tests/bin/oherr_bench
--
--  Each case reports its own time AND its own payload-allocation count, so
--  the numbers can be compared case by case.  Build with the same switches
--  and optimization level you ship with; times are only meaningful relative
--  to each other.

procedure Oherr_Bench is

   use Ada.Text_IO;
   use type Ada.Calendar.Time;

   package Heap_Result is
     new Oherr.Result (Integer, String);

   package Inline_Result is
     new Oherr.Result (Integer, String, Max_Inline_Error_Size => 64);

   Iterations : constant := 200_000;
   Checksum   : Natural := 0;

   function Double (N : Integer) return Integer is (N * 2);

   function Keep_Even (N : Integer) return Heap_Result.Result is
     (if N mod 2 = 0 then Heap_Result.Ok (N) else Heap_Result.Err ("odd"));

   procedure Report
     (Label     : String;
      Started   : Ada.Calendar.Time;
      Allocated : Natural)
   is
      Elapsed : constant Duration := Ada.Calendar.Clock - Started;
      Per_Op  : constant Long_Long_Integer :=
        Long_Long_Integer (Elapsed * 1_000_000_000.0) /
        Long_Long_Integer (Iterations);
   begin
      Put_Line (Label
                & ":" & Long_Long_Integer'Image (Per_Op) & " ns/op"
                & Natural'Image (Allocated) & " allocs");
   end Report;

begin
   --  Heap storage: two allocations per Err (control block plus element).
   declare
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Before  : constant Natural := Heap_Result.Payloads_Created;
      R : Heap_Result.Result;
   begin
      for I in 1 .. Iterations loop
         R := Heap_Result.Err ("bad input");
         Checksum := Checksum + Heap_Result.Unwrap_Err (R)'Length;
      end loop;
      Report ("heap   Err   ", Started, Heap_Result.Payloads_Created - Before);
   end;

   --  Inline storage: no payload allocation at all.
   declare
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Before  : constant Natural := Inline_Result.Payloads_Created;
      R : Inline_Result.Result;
   begin
      for I in 1 .. Iterations loop
         R := Inline_Result.Err ("bad input");
         Checksum := Checksum + Inline_Result.Unwrap_Err (R)'Length;
      end loop;
      Report ("inline Err   ", Started, Inline_Result.Payloads_Created - Before);
   end;

   --  Copying an error Result: refcount bump versus byte copy.
   declare
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Source  : constant Heap_Result.Result := Heap_Result.Err ("shared");
      Before  : constant Natural := Heap_Result.Payloads_Created;
      R : Heap_Result.Result;
   begin
      for I in 1 .. Iterations loop
         R := Source;
         Checksum := Checksum + (if Heap_Result.Is_Err (R) then 1 else 0);
      end loop;
      Report ("heap   Err cp", Started, Heap_Result.Payloads_Created - Before);
   end;

   declare
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Source  : constant Inline_Result.Result := Inline_Result.Err ("shared");
      Before  : constant Natural := Inline_Result.Payloads_Created;
      R : Inline_Result.Result;
   begin
      for I in 1 .. Iterations loop
         R := Source;
         Checksum := Checksum + (if Inline_Result.Is_Err (R) then 1 else 0);
      end loop;
      Report ("inline Err cp", Started, Inline_Result.Payloads_Created - Before);
   end;

   --  Success path: no payload involved in either strategy.
   declare
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Before  : constant Natural := Heap_Result.Payloads_Created;
      R : Heap_Result.Result;
   begin
      for I in 1 .. Iterations loop
         R := Heap_Result.Ok (I);
         R := Heap_Result.And_Then (Heap_Result.Map (R, Double'Access),
                                    Keep_Even'Access);
         Checksum := Checksum + (if Heap_Result.Is_Ok (R) then 1 else 0);
      end loop;
      Report ("Ok   Map+And ", Started, Heap_Result.Payloads_Created - Before);
   end;

   Put_Line ("payloads alive (heap)  :"
             & Natural'Image (Heap_Result.Payloads_Created
                              - Heap_Result.Payloads_Released));
   Put_Line ("payloads alive (inline):"
             & Natural'Image (Inline_Result.Payloads_Created
                              - Inline_Result.Payloads_Released));
   Put_Line ("checksum               :" & Natural'Image (Checksum));

end Oherr_Bench;