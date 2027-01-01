-- Keep leaderboard points for pending and approved submissions; remove them only when rejected.
create or replace function public.remove_recipe_contribution(
  p_user_id uuid,
  p_recipe_key text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  -- Only the shared-notebook owner can reject a submission and remove its point.
  delete from public.recipe_contributions
  where notebook_owner = auth.uid()
    and user_id = p_user_id
    and recipe_key = p_recipe_key;
end;
$$;

create or replace function public.record_approved_recipe_contribution(
  p_suggestion_id text,
  p_recipe_key text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  suggestion record;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select notebook_id, user_id, status
    into suggestion
  from public.notebook_suggestions
  where id::text = p_suggestion_id;

  if not found then
    raise exception 'Submission not found';
  end if;

  if suggestion.notebook_id <> auth.uid() then
    raise exception 'Only the notebook owner can record an approved submission';
  end if;

  if suggestion.status <> 'approved' then
    raise exception 'Only approved submissions can be recorded by the notebook owner';
  end if;

  insert into public.recipe_contributions (notebook_owner, user_id, recipe_key)
  values (auth.uid(), suggestion.user_id, p_recipe_key)
  on conflict (notebook_owner, user_id, recipe_key) do nothing;
end;
$$;

revoke all on function public.remove_recipe_contribution(uuid, text) from public;
revoke all on function public.record_approved_recipe_contribution(text, text) from public;
grant execute on function public.remove_recipe_contribution(uuid, text) to authenticated;
grant execute on function public.record_approved_recipe_contribution(text, text) to authenticated;
