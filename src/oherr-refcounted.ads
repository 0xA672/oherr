with Ada.Finalization;
with System.Atomic_Counters;

--  Internal storage shared by every Oherr.Result instantiation.  This is not
--  part of the supported API: names and behaviour may change.
--
--  Why not Ada.Containers.Indefinite_Holders: its Holder deep-copies the
--  payload on every Adjust, so every copy of an error-carrying Result
--  allocated and freed a payload copy.  Here a copy only bumps an atomic
--  counter: copying an error Result is allocation-free and O(1), on every
--  platform, instead of only on targets where GNAT substitutes its
--  reference-counted holder.
--
--  The counter is atomic, so distinct Result copies may be used from distinct
--  tasks.  As for any object with mutable parts, one Result object itself
--  must not be touched concurrently without external synchronization.
generic
   type Element_Type (<>) is private;
package Oherr.Refcounted is

   type Payload is private;
   --  A reference to one immutable payload.

   Empty : constant Payload;
   --  The absent payload; what an uninitialized Result holds.

   function Is_Empty (P : Payload) return Boolean;
   function To_Payload (E : Element_Type) return Payload;
   --  Allocates exactly one payload.  This is the only operation that
   --  allocates.

   function Element (P : Payload) return Element_Type;
   --  A copy of the payload.  Raises Constraint_Error when P is Empty;
   --  callers test Is_Empty first.

   function Same (L, R : Payload) return Boolean;
   --  True when both refer to the same payload object (O(1) equality hook).

   Allocations : Natural := 0;
   --  Number of payloads allocated by this instantiation.  Diagnostic only.

private

   type Element_Access is access Element_Type;

   type Block;
   type Block_Access is access Block;

   type Payload is new Ada.Finalization.Controlled with record
      Ref : Block_Access := null;
   end record;

   overriding procedure Adjust   (P : in out Payload);
   overriding procedure Finalize (P : in out Payload);

   type Block is record
      Count : System.Atomic_Counters.Atomic_Counter;
      --  Atomic and initialized to one, so the allocating reference owns the
      --  block from the start.
      Value : Element_Access;
   end record;

   Empty : constant Payload :=
     (Ada.Finalization.Controlled with Ref => null);

end Oherr.Refcounted;