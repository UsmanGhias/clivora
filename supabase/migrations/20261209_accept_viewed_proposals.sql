-- 20261209_accept_viewed_proposals.sql
-- Allow hiring clients to accept proposals that are in 'viewed' status
-- (set automatically when opening a magic review link) in addition to 'pending' and 'shortlisted'.

CREATE OR REPLACE FUNCTION public.connect_accept_proposal(p_proposal_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_caller_id uuid;
  v_prop record;
  v_job record;
  v_milestone_id uuid;
  v_job_title text;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT * INTO v_prop
  FROM public.connect_proposals
  WHERE id = p_proposal_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PROPOSAL_NOT_FOUND';
  END IF;

  IF v_prop.status NOT IN ('pending', 'viewed', 'shortlisted') THEN
    RAISE EXCEPTION 'ACTION_NOT_ALLOWED: Proposal status is %', v_prop.status;
  END IF;

  IF v_prop.to_user_id IS NOT NULL AND v_prop.to_user_id <> v_caller_id THEN
    IF v_prop.job_id IS NOT NULL THEN
      SELECT * INTO v_job FROM public.connect_jobs WHERE id = v_prop.job_id;
      IF NOT FOUND OR (COALESCE(v_job.posted_by, '00000000-0000-0000-0000-000000000000'::uuid) <> v_caller_id
                       AND COALESCE(v_job.claimed_by, '00000000-0000-0000-0000-000000000000'::uuid) <> v_caller_id) THEN
        RAISE EXCEPTION 'ACTION_NOT_ALLOWED: Caller does not own this proposal or job';
      END IF;
    ELSE
      RAISE EXCEPTION 'ACTION_NOT_ALLOWED: Caller is not the recipient';
    END IF;
  ELSIF v_prop.to_user_id IS NULL THEN
    IF v_prop.job_id IS NOT NULL THEN
      SELECT * INTO v_job FROM public.connect_jobs WHERE id = v_prop.job_id;
      IF NOT FOUND OR (COALESCE(v_job.posted_by, '00000000-0000-0000-0000-000000000000'::uuid) <> v_caller_id
                       AND COALESCE(v_job.claimed_by, '00000000-0000-0000-0000-000000000000'::uuid) <> v_caller_id) THEN
        RAISE EXCEPTION 'ACTION_NOT_ALLOWED: Caller does not own the job';
      END IF;
    ELSE
      RAISE EXCEPTION 'ACTION_NOT_ALLOWED: Proposal has no recipient';
    END IF;
  END IF;

  IF v_prop.job_id IS NOT NULL THEN
    SELECT title INTO v_job_title FROM public.connect_jobs WHERE id = v_prop.job_id;
  END IF;

  UPDATE public.connect_proposals
  SET
    status = 'accepted',
    to_user_id = COALESCE(to_user_id, v_caller_id),
    updated_at = now()
  WHERE id = p_proposal_id;

  SELECT id INTO v_milestone_id
  FROM public.connect_milestones
  WHERE proposal_id = p_proposal_id;

  IF v_milestone_id IS NULL THEN
    INSERT INTO public.connect_milestones (
      proposal_id,
      job_id,
      engagement_request_id,
      client_user_id,
      freelancer_user_id,
      title,
      amount,
      currency,
      status,
      notes,
      created_at,
      updated_at
    ) VALUES (
      p_proposal_id,
      v_prop.job_id,
      v_prop.request_id,
      v_caller_id,
      v_prop.from_user_id,
      COALESCE(v_job_title, 'Contract Kickoff Milestone'),
      GREATEST(COALESCE(v_prop.amount, 1), 1),
      COALESCE(v_prop.currency, 'USD'),
      'pending_funding',
      'Phase 1: Proposal accepted. Awaiting Phase 2 escrow funding checkout.',
      now(),
      now()
    )
    RETURNING id INTO v_milestone_id;
  END IF;

  INSERT INTO public.notifications (
    user_uid,
    from_uid,
    title,
    body,
    kind,
    is_read,
    created_at
  ) VALUES (
    v_prop.from_user_id,
    v_caller_id,
    'Proposal Accepted!',
    'Your proposal for "' || COALESCE(v_job_title, 'the role') || '" has been accepted. The client has been directed to fund escrow.',
    'proposal_accepted',
    false,
    now()
  );

  INSERT INTO public.clivora_events (event_type, payload)
  VALUES (
    'proposal_accepted',
    jsonb_build_object(
      'proposal_id', p_proposal_id,
      'client_id', v_caller_id,
      'freelancer_id', v_prop.from_user_id,
      'milestone_id', v_milestone_id,
      'amount', GREATEST(COALESCE(v_prop.amount, 1), 1)
    )
  );
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.connect_accept_proposal(uuid) FROM anon, PUBLIC;
GRANT EXECUTE ON FUNCTION public.connect_accept_proposal(uuid) TO authenticated, service_role;
