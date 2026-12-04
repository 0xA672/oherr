package body Test_Instances is

   overriding procedure Adjust (X : in out Tracked) is
   begin
      X.Id     := X.Id + 1;
      Adjusted := Adjusted + 1;
   end Adjust;

   overriding procedure Finalize (X : in out Tracked) is
      pragma Unreferenced (X);
   begin
      Finalized := Finalized + 1;
   end Finalize;

   overriding procedure Adjust (X : in out Fragile) is
      pragma Unreferenced (X);
   begin
      if Fragile_Armed then
         raise Fragile_Boom;
      end if;
   end Adjust;

   overriding procedure Finalize (X : in out Fragile) is
      pragma Unreferenced (X);
   begin
      null;
   end Finalize;

end Test_Instances;