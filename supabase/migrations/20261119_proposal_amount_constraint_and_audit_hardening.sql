-- 20261119_proposal_amount_constraint_and_audit_hardening.sql
-- Reconciled canonical migration aligned with clivora-os.

UPDATE public.connect_proposals
SET amount = 1
WHERE amount <= 0 OR amount IS NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'connect_proposals_positive_amount'
  ) THEN
    ALTER TABLE public.connect_proposals
      ADD CONSTRAINT connect_proposals_positive_amount CHECK (amount > 0);
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_jobs_active_search
ON public.connect_jobs USING gin (to_tsvector('english', title || ' ' || coalesce(description, '')))
WHERE status = 'published';

CREATE INDEX IF NOT EXISTS idx_connect_jobs_claimed_by
ON public.connect_jobs (claimed_by)
WHERE claimed_by IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_connect_jobs_posted_by
ON public.connect_jobs (posted_by)
WHERE posted_by IS NOT NULL;

UPDATE public.clivora_events
SET payload = jsonb_build_object('event', event_type, 'legacy_backfill', true, 'cleaned_at', now())
WHERE payload IS NULL OR payload = '{}'::jsonb OR payload = 'null'::jsonb;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'clivora_events_valid_payload'
  ) THEN
    ALTER TABLE public.clivora_events
      ADD CONSTRAINT clivora_events_valid_payload CHECK (payload IS NOT NULL AND payload <> '{}'::jsonb);
  END IF;
END $$;

ALTER TABLE public.crm_invoices
ADD COLUMN IF NOT EXISTS updated_at timestamptz DEFAULT now();

ALTER FUNCTION public.process_outreach_clients_batch(integer) SET search_path = public, pg_temp;
