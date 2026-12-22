-- Database-level guarantees. The application checks the same rules, but a bug in
-- application code must not be able to corrupt the books.

ALTER TABLE "bank_accounts"
  ADD CONSTRAINT "bank_accounts_available_non_negative" CHECK ("available_minor" >= 0),
  ADD CONSTRAINT "bank_accounts_ledger_covers_available" CHECK ("ledger_minor" >= "available_minor"),
  ADD CONSTRAINT "bank_accounts_limit_positive" CHECK ("daily_transfer_limit_minor" >= 0);
ALTER TABLE "transactions"
  ADD CONSTRAINT "transactions_amount_positive" CHECK ("amount_minor" > 0),
  ADD CONSTRAINT "transactions_distinct_accounts" CHECK ("source_account_id" IS DISTINCT FROM "destination_account_id");
ALTER TABLE "ledger_entries"
  ADD CONSTRAINT "ledger_entries_amount_positive" CHECK ("amount_minor" > 0);
ALTER TABLE "savings_goals"
  ADD CONSTRAINT "savings_goals_saved_non_negative" CHECK ("saved_minor" >= 0),
  ADD CONSTRAINT "savings_goals_target_positive" CHECK ("target_minor" > 0);
ALTER TABLE "budgets"
  ADD CONSTRAINT "budgets_limit_positive" CHECK ("limit_minor" > 0);

-- Debits must equal credits for every transaction, checked at COMMIT.
CREATE FUNCTION assert_transaction_balanced() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  difference numeric;
BEGIN
  SELECT COALESCE(SUM(CASE WHEN direction = 'CREDIT' THEN amount_minor ELSE -amount_minor END), 0)
    INTO difference FROM ledger_entries WHERE transaction_id = NEW.transaction_id;
  IF difference <> 0 THEN
    RAISE EXCEPTION 'Unbalanced ledger transaction %: difference %', NEW.transaction_id, difference
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NULL;
END $$;

CREATE CONSTRAINT TRIGGER ledger_entries_balanced
  AFTER INSERT ON "ledger_entries"
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION assert_transaction_balanced();

-- Ledger entries and audit logs are append-only. Corrections are new entries.
CREATE FUNCTION reject_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION '% is append-only', TG_TABLE_NAME;
END $$;

CREATE TRIGGER ledger_entries_append_only BEFORE UPDATE OR DELETE ON "ledger_entries"
  FOR EACH ROW EXECUTE FUNCTION reject_mutation();
CREATE TRIGGER audit_logs_append_only BEFORE UPDATE OR DELETE ON "audit_logs"
  FOR EACH ROW EXECUTE FUNCTION reject_mutation();

-- Reference data every environment needs.
INSERT INTO "ledger_accounts" ("id", "code", "kind", "name") VALUES
  (gen_random_uuid(), 'SYS_FUNDING', 'SYSTEM', 'Simulated external funding'),
  (gen_random_uuid(), 'SYS_BILLERS', 'SYSTEM', 'Simulated biller settlement'),
  (gen_random_uuid(), 'SYS_MERCHANTS', 'SYSTEM', 'Simulated card merchant settlement');

INSERT INTO "billers" ("id", "code", "name", "category") VALUES
  (gen_random_uuid(), 'DEMO_POWER', 'Demo City Power', 'ELECTRICITY'),
  (gen_random_uuid(), 'DEMO_GRID', 'Sample State Grid', 'ELECTRICITY'),
  (gen_random_uuid(), 'DEMO_WATER', 'Demo Water Board', 'WATER'),
  (gen_random_uuid(), 'DEMO_MOBILE', 'Demo Mobile Prepaid', 'MOBILE'),
  (gen_random_uuid(), 'DEMO_FIBRE', 'Sample Fibre Internet', 'INTERNET'),
  (gen_random_uuid(), 'DEMO_CARD', 'Demo Credit Card', 'CREDIT_CARD'),
  (gen_random_uuid(), 'DEMO_GAS', 'Sample Piped Gas', 'GAS');
