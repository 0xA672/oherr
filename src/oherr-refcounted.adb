with Ada.Unchecked_Deallocation;

package body Oherr.Refcounted is

   use type System.Atomic_Counters.Atomic_Unsigned;

   procedure Free_Element is
     new Ada.Unchecked_Deallocation (Element_Type, Element_Access);

   procedure Free_Block is
     new Ada.Unchecked_Deallocation (Block, Block_Access);

   --  Diagnostics.  Both are atomic: Err can be called concurrently from
   --  several tasks even though a single Result object cannot.
   Allocated : aliased System.Atomic_Counters.Atomic_Unsigned := 0;
   Released  : aliased System.Atomic_Counters.Atomic_Unsigned := 0;

   --  The counters wrap modulo 2**32; halving them keeps the conversion to
   --  Natural in range without ever raising.
   Half : constant System.Atomic_Counters.Atomic_Unsigned := 2 ** 31;

   function Allocations return Natural is
     (Natural (Allocated mod Half));

   function Releases return Natural is
     (Natural (Released mod Half));

   function Is_Empty (P : Payload) return Boolean is (P.Ref = null);

   function To_Payload (E : Element_Type) return Payload is
      Ref : Block_Access := new Block;
   begin
      begin
         --  The qualified expression is what lets an indefinite Element_Type
         --  (e.g. String) be allocated with its own bounds.
         Ref.Value := new Element_Type'(E);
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

   function Element (P : Payload) return Element_Type is
   begin
      if P.Ref = null then
         raise Constraint_Error with "Oherr: absent payload";
      end if;

      return P.Ref.Value.all;
   end Element;

end Oherr.Refcounted;