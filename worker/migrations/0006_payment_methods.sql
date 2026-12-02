-- Your own payment methods ("AmBank Visa", "Maybank debit", "TNG"). Each has a type, which keeps the rules
-- working (SPayLater stays out of the weekly cap). Entries keep their type and also the method's name.
CREATE TABLE payment_methods (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  type TEXT NOT NULL CHECK (type IN ('cash','debit','credit_card','spaylater','ewallet')),
  sort_order INTEGER NOT NULL DEFAULT 0
);

INSERT INTO payment_methods (name, type, sort_order) VALUES
  ('E-wallet','ewallet',1),('Debit','debit',2),('Credit card','credit_card',3),('Cash','cash',4),('SPayLater','spaylater',5);

ALTER TABLE transactions ADD COLUMN payment_method TEXT;
ALTER TABLE recurring ADD COLUMN payment_method TEXT;
