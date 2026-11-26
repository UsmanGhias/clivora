-- Migration: 20261126_audit_remediation_hardening.sql
-- Comprehensive security, IDOR, privilege-guard, and missing-RPC remediation.

begin;

-- ---------------------------------------------------------------------------
-- 1. is_admin() / is_super_admin(): blocked or restricted profiles must lose privileges
-- ---------------------------------------------------------------------------
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and (p.role = 'admin' or p.account_type = 'admin')
      and not coalesce(p.is_blocked, false)
      and not coalesce(p.is_restricted, false)
  );
$$;

create or replace function public.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.admin_allowlist a
    join public.profiles p on lower(p.email) = lower(a.email)
    where p.id = auth.uid()
      and a.is_super = true
      and not coalesce(p.is_blocked, false)
      and not coalesce(p.is_restricted, false)
  );
$$;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;
revoke all on function public.is_super_admin() from public, anon;
grant execute on function public.is_super_admin() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Exempt trusted backend/service_role contexts from client profile guard triggers
-- ---------------------------------------------------------------------------
create or replace function public.profiles_protect_privileged_columns()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if current_user in ('postgres', 'supabase_admin')
     or coalesce(auth.role(), '') = 'service_role'
     or coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role'
     or public.is_admin() then
    return new;
  end if;

  if new.role is distinct from old.role then
    raise exception 'cannot change role';
  end if;
  if new.account_type is distinct from old.account_type
     and old.account_type is not null
     and old.account_type <> '' then
    raise exception 'cannot change account_type';
  end if;
  if new.is_blocked is distinct from old.is_blocked then
    raise exception 'cannot change is_blocked';
  end if;
  if new.is_restricted is distinct from old.is_restricted then
    raise exception 'cannot change is_restricted';
  end if;
  if new.subscription_plan is distinct from old.subscription_plan then
    raise exception 'cannot change subscription_plan';
  end if;
  return new;
end;
$function$;

create or replace function public.lock_profile_account_type()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_is_service boolean :=
    current_user in ('postgres', 'supabase_admin')
    or coalesce(auth.role(), '') = 'service_role'
    or coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role';
begin
  if tg_op = 'INSERT' then
    if new.account_type is null or new.account_type = '' then
      new.account_type := 'freelancer';
    end if;
    if new.account_type_locked is null then
      new.account_type_locked := false;
    end if;
    if not v_is_service then
      if new.account_type = 'admin' then
        new.account_type := 'freelancer';
      end if;
      if new.role = 'admin' and not public.is_allowlisted_admin(new.email) then
        new.role := 'user';
      end if;
    end if;
    return new;
  end if;

  if v_is_service then
    return new;
  end if;

  if new.account_type = 'admin' and old.account_type in ('client', 'freelancer') then
    new.account_type := old.account_type;
  end if;

  if new.role = 'admin'
     and not public.is_allowlisted_admin(new.email)
     and not public.is_super_admin() then
    raise exception 'Admin role can only be assigned by super admin.';
  end if;

  if old.account_type_locked
     and new.account_type is distinct from old.account_type
     and not public.is_admin() then
    raise exception 'Account type is locked. One email cannot be both freelancer and client.';
  end if;

  if old.account_type_locked
     and new.role is distinct from old.role
     and not public.is_super_admin() then
    raise exception 'Only super admin can change user roles.';
  end if;

  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Close crm_time_entries cross-project client IDOR
-- ---------------------------------------------------------------------------
drop policy if exists crm_time_entries_shared_client_select on public.crm_time_entries;
drop policy if exists crm_time_entries_shared_client_update on public.crm_time_entries;
drop policy if exists "crm_time_entries_select" on public.crm_time_entries;
drop policy if exists "crm_time_entries_update" on public.crm_time_entries;

create policy "crm_time_entries_select"
  on public.crm_time_entries
  for select
  to authenticated
  using (
    owner_uid = (select auth.uid())
    or exists (
      select 1
      from public.project_shares ps
      join public.crm_projects cp
        on cp.owner_uid = ps.freelancer_uid
       and cp.local_id = ps.local_project_id
      where cp.id = crm_time_entries.project_id
        and ps.freelancer_uid = crm_time_entries.owner_uid
        and (
          ps.client_uid = (select auth.uid())
          or lower(ps.client_email) = lower(coalesce((select public.my_email()), ''))
        )
    )
  );

create policy "crm_time_entries_update"
  on public.crm_time_entries
  for update
  to authenticated
  using (
    owner_uid = (select auth.uid())
    or exists (
      select 1
      from public.project_shares ps
      join public.crm_projects cp
        on cp.owner_uid = ps.freelancer_uid
       and cp.local_id = ps.local_project_id
      where cp.id = crm_time_entries.project_id
        and ps.freelancer_uid = crm_time_entries.owner_uid
        and (
          ps.client_uid = (select auth.uid())
          or lower(ps.client_email) = lower(coalesce((select public.my_email()), ''))
        )
    )
  )
  with check (
    owner_uid = (select auth.uid())
    or exists (
      select 1
      from public.project_shares ps
      join public.crm_projects cp
        on cp.owner_uid = ps.freelancer_uid
       and cp.local_id = ps.local_project_id
      where cp.id = crm_time_entries.project_id
        and ps.freelancer_uid = crm_time_entries.owner_uid
        and (
          ps.client_uid = (select auth.uid())
          or lower(ps.client_email) = lower(coalesce((select public.my_email()), ''))
        )
    )
  );

-- ---------------------------------------------------------------------------
-- 4. Close promo_codes direct table exposure
-- ---------------------------------------------------------------------------
drop policy if exists "promo_codes_select_anon" on public.promo_codes;
drop policy if exists "promo_codes_select_authenticated" on public.promo_codes;
drop policy if exists "promo_codes_read_active" on public.promo_codes;
drop policy if exists "promo_codes_admin" on public.promo_codes;

create policy "promo_codes_select_admin"
  on public.promo_codes
  for select
  to authenticated
  using ((select public.is_admin()));

-- ---------------------------------------------------------------------------
-- 5. Guard team_invites updates so invitees cannot escalate role or owner_uid
-- ---------------------------------------------------------------------------
create or replace function public.team_invites_guard_invitee_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_is_service boolean :=
    current_user in ('postgres', 'supabase_admin')
    or coalesce(auth.role(), '') = 'service_role'
    or coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role';
begin
  if v_is_service or auth.uid() = old.owner_uid or public.is_admin() then
    return new;
  end if;

  if new.id is distinct from old.id
     or new.owner_uid is distinct from old.owner_uid
     or lower(new.invitee_email) is distinct from lower(old.invitee_email)
     or new.role is distinct from old.role
     or new.project_share_id is distinct from old.project_share_id
     or new.project_name is distinct from old.project_name
     or new.created_at is distinct from old.created_at then
    raise exception 'ACTION_NOT_ALLOWED: Invitees may only respond to invite status.';
  end if;

  if new.status not in ('accepted', 'declined') then
    raise exception 'ACTION_NOT_ALLOWED: Invalid invite response status.';
  end if;

  if new.invitee_uid is not null and new.invitee_uid <> auth.uid() then
    raise exception 'ACTION_NOT_ALLOWED: Cannot bind invite to another user.';
  end if;

  return new;
end;
$$;

drop trigger if exists team_invites_guard_invitee_update_trg on public.team_invites;
create trigger team_invites_guard_invitee_update_trg
  before update on public.team_invites
  for each row execute function public.team_invites_guard_invitee_update();

-- ---------------------------------------------------------------------------
-- 6. Implement missing RPCs: connect_shortlist_proposal, connect_decline_proposal,
--    and connect_submit_job_proposal (server-side job proposal without email leak)
-- ---------------------------------------------------------------------------
create or replace function public.connect_shortlist_proposal(p_proposal_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_prop record;
begin
  if v_uid is null then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  select p.id, p.to_user_id, p.job_id, p.status, j.posted_by, j.claimed_by
    into v_prop
  from public.connect_proposals p
  left join public.connect_jobs j on j.id = p.job_id
  where p.id = p_proposal_id
  for update of p;

  if not found then
    raise exception 'PROPOSAL_NOT_FOUND';
  end if;

  if v_prop.to_user_id is distinct from v_uid
     and v_prop.posted_by is distinct from v_uid
     and v_prop.claimed_by is distinct from v_uid
     and not public.is_admin() then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  if v_prop.status not in ('pending', 'viewed', 'shortlisted') then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  update public.connect_proposals
     set status = 'shortlisted',
         updated_at = now()
   where id = p_proposal_id;
end;
$$;

create or replace function public.connect_decline_proposal(p_proposal_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_prop record;
begin
  if v_uid is null then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  select p.id, p.to_user_id, p.job_id, p.status, j.posted_by, j.claimed_by
    into v_prop
  from public.connect_proposals p
  left join public.connect_jobs j on j.id = p.job_id
  where p.id = p_proposal_id
  for update of p;

  if not found then
    raise exception 'PROPOSAL_NOT_FOUND';
  end if;

  if v_prop.to_user_id is distinct from v_uid
     and v_prop.posted_by is distinct from v_uid
     and v_prop.claimed_by is distinct from v_uid
     and not public.is_admin() then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  if v_prop.status = 'accepted' then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  update public.connect_proposals
     set status = 'declined',
         updated_at = now()
   where id = p_proposal_id;
end;
$$;

create or replace function public.connect_submit_job_proposal(
  p_job_id uuid,
  p_amount numeric,
  p_currency text default 'USD',
  p_timeline_days integer default 7,
  p_message text default ''
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid := gen_random_uuid();
  v_job record;
  v_to_uid uuid;
begin
  if v_uid is null then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  perform public.connect_require_pro_plus();

  if p_amount is null or p_amount <= 0 then
    raise exception 'INVALID_AMOUNT: Proposal amount must be greater than 0';
  end if;

  select id, posted_by, claimed_by, company_name, company_email, is_public, status
    into v_job
  from public.connect_jobs
  where id = p_job_id
  limit 1;

  if not found or not coalesce(v_job.is_public, false) or v_job.status <> 'published' then
    raise exception 'JOB_NOT_FOUND';
  end if;

  v_to_uid := coalesce(v_job.claimed_by, v_job.posted_by);
  if v_to_uid = v_uid then
    raise exception 'ACTION_NOT_ALLOWED';
  end if;

  perform public.connect_spend_credits('proposal', 'connect_proposal', v_id, 'proposal:' || v_id::text);

  insert into public.connect_proposals (
    id,
    from_user_id,
    to_user_id,
    job_id,
    amount,
    currency,
    timeline_days,
    message,
    status,
    client_name,
    client_email,
    review_token
  ) values (
    v_id,
    v_uid,
    v_to_uid,
    v_job.id,
    p_amount,
    coalesce(nullif(upper(trim(p_currency)), ''), 'USD'),
    greatest(1, coalesce(p_timeline_days, 7)),
    coalesce(trim(p_message), ''),
    'pending',
    nullif(v_job.company_name, ''),
    nullif(v_job.company_email, ''),
    encode(gen_random_bytes(24), 'hex')
  );

  return v_id;
end;
$$;

revoke all on function public.connect_shortlist_proposal(uuid) from public, anon;
grant execute on function public.connect_shortlist_proposal(uuid) to authenticated, service_role;

revoke all on function public.connect_decline_proposal(uuid) from public, anon;
grant execute on function public.connect_decline_proposal(uuid) to authenticated, service_role;

revoke all on function public.connect_submit_job_proposal(uuid, numeric, text, integer, text) from public, anon;
grant execute on function public.connect_submit_job_proposal(uuid, numeric, text, integer, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 7. Prevent self-funded escrow bypass on connect_transition_milestone
-- ---------------------------------------------------------------------------
create or replace function public.connect_transition_milestone(p_milestone_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_m public.connect_milestones;
  v_is_service boolean :=
    current_user in ('postgres', 'supabase_admin')
    or coalesce(auth.role(), '') = 'service_role'
    or coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role';
begin
  if p_status not in ('pending', 'pending_funding', 'funded', 'submitted', 'released', 'disputed', 'cancelled') then
    raise exception 'ACTION_NOT_ALLOWED: Invalid status';
  end if;

  select * into v_m from public.connect_milestones where id = p_milestone_id for update;
  if not found then
    raise exception 'MILESTONE_NOT_FOUND';
  end if;

  if not v_is_service
     and v_m.client_user_id <> auth.uid()
     and v_m.freelancer_user_id <> auth.uid()
     and not public.is_admin() then
    raise exception 'ACTION_NOT_ALLOWED: Unauthorized for milestone';
  end if;

  -- Escrow funding must only occur from verified payment webhook / admin context
  if p_status = 'funded' and not v_is_service and not public.is_admin() then
    raise exception 'ACTION_NOT_ALLOWED: Complete escrow checkout to fund milestone';
  end if;

  -- Releasing requires settled/submitted state plus client or admin/service authority
  if p_status = 'released' then
    if not v_is_service and auth.uid() <> v_m.client_user_id and not public.is_admin() then
      raise exception 'ACTION_NOT_ALLOWED: Only hiring client or admin may release escrow';
    end if;
    if v_m.status not in ('funded', 'submitted') and not public.is_admin() then
      raise exception 'ACTION_NOT_ALLOWED: Unfunded milestone cannot be released';
    end if;
  end if;

  if p_status = 'cancelled'
     and not v_is_service
     and (auth.uid() <> v_m.client_user_id or v_m.status not in ('pending', 'pending_funding'))
     and not public.is_admin() then
    raise exception 'ACTION_NOT_ALLOWED: Cannot cancel funded/active milestone';
  end if;

  update public.connect_milestones set
    status = p_status,
    updated_at = now(),
    funded_at = case when p_status = 'funded' then coalesce(funded_at, now()) else funded_at end,
    released_at = case when p_status = 'released' then coalesce(released_at, now()) else released_at end,
    disputed_at = case when p_status = 'disputed' then coalesce(disputed_at, now()) else disputed_at end
  where id = p_milestone_id;
end;
$$;

revoke execute on function public.connect_transition_milestone(uuid, text) from anon, public;
grant execute on function public.connect_transition_milestone(uuid, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 8. Server-only table for Google OAuth refresh tokens (away from user_metadata)
-- ---------------------------------------------------------------------------
create table if not exists public.user_integration_tokens (
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null,
  refresh_token text not null,
  email text,
  updated_at timestamptz not null default now(),
  primary key (user_id, provider)
);

alter table public.user_integration_tokens enable row level security;
revoke all on table public.user_integration_tokens from public, anon, authenticated;

comment on table public.user_integration_tokens is
  'Deny-all client table for OAuth refresh tokens. Accessible only via service_role on server routes.';

commit;
