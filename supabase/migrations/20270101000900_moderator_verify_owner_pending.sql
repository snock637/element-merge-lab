-- Let assigned moderators verify owner-added unverified merges.
-- Moderators can only approve; they cannot reject or delete notebook data.
create or replace function public.approve_owner_notebook_pending_merge(p_merge_id text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid;
  v_notebook jsonb;
  v_merge jsonb;
  v_next_id bigint;
  v_recipes jsonb;
  v_unverified jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select notebook_owner
    into v_owner
  from public.notebook_members
  where member_id = auth.uid()
    and role = 'moderator'
  limit 1;

  if v_owner is null then
    raise exception 'Moderator permission required';
  end if;

  select notebook
    into v_notebook
  from public.recipe_notebooks
  where user_id = v_owner
  for update;

  if v_notebook is null then
    raise exception 'Shared notebook not found';
  end if;

  select item
    into v_merge
  from jsonb_array_elements(coalesce(v_notebook->'unverified', '[]'::jsonb)) item
  where item->>'id' = p_merge_id
  limit 1;

  if v_merge is null then
    raise exception 'Pending merge not found';
  end if;

  v_next_id := greatest(coalesce((v_notebook->>'nextId')::bigint, 1), 1);
  v_recipes := coalesce(v_notebook->'recipes', '[]'::jsonb);

  if not exists (
    select 1
    from jsonb_array_elements(v_recipes) recipe
    where recipe->>'a' = v_merge->>'a'
      and recipe->>'b' = v_merge->>'b'
      and recipe->>'result' = v_merge->>'result'
      and recipe->>'status' = 'confirmed'
  ) then
    v_recipes := v_recipes || jsonb_build_array(jsonb_build_object(
      'id', v_next_id,
      'a', v_merge->>'a',
      'b', v_merge->>'b',
      'result', v_merge->>'result',
      'status', 'confirmed',
      'createdAt', to_jsonb(now())
    ));
    v_next_id := v_next_id + 1;
  end if;

  select coalesce(jsonb_agg(item), '[]'::jsonb)
    into v_unverified
  from jsonb_array_elements(coalesce(v_notebook->'unverified', '[]'::jsonb)) item
  where item->>'id' <> p_merge_id;

  update public.recipe_notebooks
  set notebook = jsonb_set(
      jsonb_set(
        jsonb_set(v_notebook, '{recipes}', v_recipes, true),
        '{unverified}', v_unverified, true
      ),
      '{nextId}', to_jsonb(v_next_id), true
    ),
    updated_at = now()
  where user_id = v_owner;

  return true;
end;
$$;

revoke all on function public.approve_owner_notebook_pending_merge(text) from public;
grant execute on function public.approve_owner_notebook_pending_merge(text) to authenticated;
