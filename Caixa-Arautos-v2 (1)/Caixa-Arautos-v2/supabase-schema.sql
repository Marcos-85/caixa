-- CAIXA ARAUTOS V2 — execute no SQL Editor do Supabase.
-- Roles: admin, tesoureiro, membro.
-- Todos os usuários autenticados podem consultar. Apenas admin/tesoureiro alteram.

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
  name text not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('entrada','saida')),
  description text not null,
  category text not null,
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

-- Cria automaticamente um perfil de membro quando uma conta é criada no Auth.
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
    coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1)),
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

-- Função segura para verificar permissões sem recursão nas políticas de profiles.
create or replace function public.is_finance_manager()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.role in ('admin','tesoureiro')
  );
$$;

alter table public.profiles enable row level security;
alter table public.members enable row level security;
alter table public.transactions enable row level security;

-- Perfis: usuário vê o próprio perfil; responsáveis veem todos.
drop policy if exists "profile read self or managers" on public.profiles;
create policy "profile read self or managers" on public.profiles
for select to authenticated
using (id = (select auth.uid()) or public.is_finance_manager());

-- Nenhum usuário altera sua própria role pelo aplicativo.
drop policy if exists "managers update profiles" on public.profiles;
create policy "managers update profiles" on public.profiles
for update to authenticated
using (public.is_finance_manager())
with check (public.is_finance_manager());

-- Membros: todos consultam; responsáveis cadastram, editam e desativam.
drop policy if exists "authenticated read members" on public.members;
create policy "authenticated read members" on public.members
for select to authenticated using (true);

drop policy if exists "managers insert members" on public.members;
create policy "managers insert members" on public.members
for insert to authenticated with check (public.is_finance_manager());

drop policy if exists "managers update members" on public.members;
create policy "managers update members" on public.members
for update to authenticated using (public.is_finance_manager())
with check (public.is_finance_manager());

-- Movimentações: todos consultam; somente responsáveis inserem, editam e excluem.
drop policy if exists "authenticated read transactions" on public.transactions;
create policy "authenticated read transactions" on public.transactions
for select to authenticated using (true);

drop policy if exists "managers insert transactions" on public.transactions;
create policy "managers insert transactions" on public.transactions
for insert to authenticated
with check (public.is_finance_manager() and created_by = (select auth.uid()));

drop policy if exists "managers update transactions" on public.transactions;
create policy "managers update transactions" on public.transactions
for update to authenticated
using (public.is_finance_manager())
with check (public.is_finance_manager());

drop policy if exists "managers delete transactions" on public.transactions;
create policy "managers delete transactions" on public.transactions
for delete to authenticated using (public.is_finance_manager());

-- IMPORTANTE: depois de criar sua conta no Authentication > Users,
-- execute os comandos abaixo substituindo o e-mail e ajustando os responsáveis.
-- Promova a primeira conta a admin:
-- update public.profiles p set role = 'admin'
-- from auth.users u where p.id = u.id and u.email = 'SEU_EMAIL';
-- Promova tesoureiros:
-- update public.profiles p set role = 'tesoureiro'
-- from auth.users u where p.id = u.id and u.email = 'EMAIL_DO_TESOUREIRO';

-- Recomendação: desative o cadastro público (Signups) em
-- Authentication > Settings, e crie as contas dos membros pelo painel
-- Supabase > Authentication > Users > Add user.
