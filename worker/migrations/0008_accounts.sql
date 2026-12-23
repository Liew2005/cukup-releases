-- Payment methods become accounts: each can have a bank, the last 4 digits (never the full number) and a card colour.
-- wallet_name is what Google Wallet calls the card, so payments still find an account that was renamed.
ALTER TABLE payment_methods ADD COLUMN bank TEXT;
ALTER TABLE payment_methods ADD COLUMN last4 TEXT;
ALTER TABLE payment_methods ADD COLUMN color TEXT;
ALTER TABLE payment_methods ADD COLUMN wallet_name TEXT;

-- Cards that Google Wallet added end in their last 4 digits.
UPDATE payment_methods SET last4 = substr(name, -4), wallet_name = name
WHERE type IN ('credit_card', 'debit') AND name GLOB '*[^0-9][0-9][0-9][0-9][0-9]';
