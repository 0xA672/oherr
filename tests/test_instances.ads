--  Library-level instantiations.  They are deliberately declared at library
--  level so that callbacks used from nested scopes are statically deeper than
--  the access types -- the case that used to be illegal with named
--  access-to-subprogram formal types (review finding C1).
with Ada.Finalization;
with Oherr.Result;

package Test_Instances is

   --  A controlled element type used to check that copying a Result neither
   --  leaks nor double-frees its payload.  Only Adjust and Finalize are
   --  counted: an object built in place (an aggregate or a build-in-place
   --  return) can be finalized without ever being adjusted, so the counters
   --  only support the inequalities asserted by the tests.
   type Tracked is new Ada.Finalization.Controlled with record
      Value : Integer := 0;
      Id    : Integer := 0;
   end record;

   overriding procedure Adjust    (X : in out Tracked);
   overriding procedure Finalize  (X : in out Tracked);

   Adjusted  : Natural := 0;
   Finalized : Natural := 0;

   --  Default storage: every error payload on the heap, reference counted.
   package Test_Result is new Oherr.Result (Integer, String);

   --  Second instantiation, used to prove the exceptions are distinct.
   package Other_Result is new Oherr.Result (Integer, String);

   --  Controlled payloads (heap storage).
   package Tracked_Result is new Oherr.Result (Tracked, Tracked);

   --  Inline storage: errors up to 64 stream elements live inside Result.
   package Inline_Result is new Oherr.Result
     (Integer, String, Max_Inline_Error_Size => 64);

end Test_Instances;