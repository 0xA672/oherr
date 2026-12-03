--  Oherr: a Rust-style Result type for Ada.
--
--  The functional unit is the generic child package Oherr.Result, so that a
--  with clause mirrors the crate name:
--
--     with Oherr.Result;
--     package Int_Result is new Oherr.Result (Integer, String);
package Oherr is
   pragma Pure;
end Oherr;