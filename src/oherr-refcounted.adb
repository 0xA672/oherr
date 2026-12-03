with Ada.Unchecked_Deallocation;

package body Oherr.Refcounted is

   procedure Free_Element is
     new Ada.Unchecked_Deallocation (Element_Type, Element_Access);

   procedure Free_Block is
     new Ada.Unchecked_Deallocation (Block, Block_Access);

   function Is_Empty (P : Payload) return Boolean is (P.Ref = null);

   function Same (L, R : Payload) return Boolean is (L.Ref = R.Ref);

   function To_Payload (E : Element_Type) return Payload is
      Ref : constant Block_Access := new Block;
   begin
      --  The qualified expression is what lets an indefinite Element_Type
      --  (e.g. String) be allocated with its own bounds.
      Ref.Value := new Element_Type'(E);
      Allocations := Allocations + 1;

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