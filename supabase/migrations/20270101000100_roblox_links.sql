create table if not exists public.roblox_links (
  user_id uuid primary key references auth.users(id) on delete cascade,
  roblox_user_id text not null unique,
  username text not null,
  display_name text,
  profile_url text,
  linked_at timestamptz not null default now()
);

alter table public.roblox_links enable row level security;

grant select, insert, update, delete on public.roblox_links to authenticated;

drop policy if exists "Users can view their own Roblox link" on public.roblox_links;
create policy "Users can view their own Roblox link"
  on public.roblox_links for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users can create their own Roblox link" on public.roblox_links;
create policy "Users can create their own Roblox link"
  on public.roblox_links for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "Users can update their own Roblox link" on public.roblox_links;
create policy "Users can update their own Roblox link"
  on public.roblox_links for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Users can delete their own Roblox link" on public.roblox_links;
create policy "Users can delete their own Roblox link"
  on public.roblox_links for delete
  to authenticated
  using (auth.uid() = user_id);
