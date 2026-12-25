-- Migration: 20261225_revoke_trigger_fn_execute.sql
-- Trigger functions should not be directly callable by anon or authenticated clients.

revoke all on function public.team_invites_guard_invitee_update() from public, anon, authenticated;
