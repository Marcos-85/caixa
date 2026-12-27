-- CAIXA ARAUTOS V2 — SQL revisado
-- Execute no SQL Editor do Supabase em um projeto novo ou após revisar
-- as políticas existentes. Este script remove políticas anteriores destas
-- três tabelas para evitar que políticas permissivas antigas continuem valendo.

begin;

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  role text not null default 'membro'
    check (role in ('admin','tesoureiro','membro')),
  created_at timestamptz not null default now()
);

create table if not exists public.members (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('entrada','saida')),
  description text not null check (length(trim(description)) > 0),
  category text not null check (length(trim(category)) > 0),
  amount numeric(12,2) not null check (amount > 0),
  transaction_date date not null default current_date,
  member_id uuid references public.members(id) on delete set null,
  notes text,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create index if not exists transactions_date_idx
  on public.transactions(transaction_date desc);
create index if not exists transactions_member_idx
  on public.transactions(member_id);

-- Perfil automático: toda conta nova começa como membro.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name, role)
  values (
    new.id,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
             split_part(coalesce(new.email, ''), '@', 1)),
    'membro'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- Consulta de permissão sem recursão de RLS.
create or replace function public.is_finance_manager()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.role in ('admin', 'tesoureiro')
  );
$$;

-- Somente usuários autenticados podem consultar esta função.
revoke all on function public.is_finance_manager() from public;
revoke all on function public.is_finance_manager() from anon;
grant execute on function public.is_finance_manager() to authenticated;

-- Impede que um responsável altere o autor original ou a data de criação
-- de um lançamento ao editar o restante dos campos.
create or replace function public.keep_transaction_origin()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.created_by := old.created_by;
  new.created_at := old.created_at;
  return new;
end;
$$;

drop trigger if exists keep_transaction_origin_trigger on public.transactions;
create trigger keep_transaction_origin_trigger
before update on public.transactions
for each row execute procedure public.keep_transaction_origin();

-- RLS ligado em todas as tabelas.
alter table public.profiles enable row level security;
alter table public.members enable row level security;
alter table public.transactions enable row level security;

-- Remove TODAS as políticas anteriores destas tabelas.
-- Isso evita que uma política permissiva antiga seja somada às novas.
do $$
declare pol record;
begin
  for pol in
    select schemaname, tablename, policyname
    from pg_policies
    where schemaname = 'public'
      and tablename in ('profiles', 'members', 'transactions')
  loop
    execute format('drop policy if exists %I on %I.%I',
                   pol.policyname, pol.schemaname, pol.tablename);
  end loop;
end;
$$;

-- Remove privilégios diretos e concede apenas o necessário a authenticated.
revoke all on table public.profiles from public, anon, authenticated;
revoke all on table public.members from public, anon, authenticated;
revoke all on table public.transactions from public, anon, authenticated;

grant select on table public.profiles to authenticated;
grant select, insert, update on table public.members to authenticated;
grant select, insert, update, delete on table public.transactions to authenticated;

-- PROFILES: cada usuário vê o próprio perfil; responsáveis veem todos.
-- Não há INSERT/UPDATE/DELETE pelo aplicativo. Mudança de papel é feita
-- pelo administrador no SQL Editor, nunca pelo navegador.
create policy "profiles_select_self_or_managers"
on public.profiles
for select to authenticated
using (id = (select auth.uid()) or public.is_finance_manager());

-- MEMBERS: todos consultam; responsáveis inserem e atualizam/desativam.
create policy "members_select_authenticated"
on public.members
for select to authenticated
using (true);

create policy "members_insert_managers"
on public.members
for insert to authenticated
with check (public.is_finance_manager());

create policy "members_update_managers"
on public.members
for update to authenticated
using (public.is_finance_manager())
with check (public.is_finance_manager());

-- TRANSACTIONS: todos consultam; apenas responsáveis gerenciam.
create policy "transactions_select_authenticated"
on public.transactions
for select to authenticated
using (true);

create policy "transactions_insert_managers"
on public.transactions
for insert to authenticated
with check (
  public.is_finance_manager()
  and created_by = (select auth.uid())
);

create policy "transactions_update_managers"
on public.transactions
for update to authenticated
using (public.is_finance_manager())
with check (public.is_finance_manager());

create policy "transactions_delete_managers"
on public.transactions
for delete to authenticated
using (public.is_finance_manager());

commit;

-- DEPOIS de criar as contas em Authentication > Users:
-- Promover o administrador:
-- update public.profiles p
-- set role = 'admin'
-- from auth.users u
-- where p.id = u.id and u.email = 'SEU_EMAIL';
--
-- Promover tesoureiros:
-- update public.profiles p
-- set role = 'tesoureiro'
-- from auth.users u
-- where p.id = u.id and u.email = 'EMAIL_DO_TESOUREIRO';
--
-- Segurança operacional:
-- 1. Desative signups públicos em Authentication > Settings.
-- 2. Nunca coloque a chave service_role no HTML/JavaScript.
-- 3. Crie contas somente para pessoas autorizadas.
-- 4. Teste com uma conta membro e outra tesoureiro antes de usar valores reais.
