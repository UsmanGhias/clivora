-- Migration: 20261126_02_column_grants_post_rollout.sql
-- Post-rollout column-level SELECT restriction.
-- Apply AFTER Clivora Web (>= 4.2.4) and Mobile (>= 5.6.4) clients stop
-- requesting select=* or company_email/claim_token/review_token from the browser.

begin;

revoke select on public.connect_jobs from anon, authenticated;
grant select (
  id,
  title,
  company_name,
  company_domain,
  description,
  category,
  tags,
  salary_min,
  salary_max,
  currency,
  location,
  job_type,
  source,
  source_id,
  source_url,
  seo_slug,
  status,
  is_public,
  posted_by,
  claimed_by,
  language,
  expires_at,
  created_at,
  updated_at
) on public.connect_jobs to anon, authenticated;

revoke select on public.connect_proposals from anon, authenticated;
grant select (
  id,
  from_user_id,
  to_user_id,
  need_id,
  request_id,
  job_id,
  amount,
  currency,
  timeline_days,
  message,
  status,
  is_viewed,
  viewed_at,
  client_name,
  created_at,
  updated_at
) on public.connect_proposals to anon, authenticated;

commit;
