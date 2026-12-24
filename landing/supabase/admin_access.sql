-- 랜딩 페이지 signups 접근 제어
-- 방문자(anon): 신청서 제출(insert)과 신청자 수 조회(signup_count)만 가능
-- 관리자: Supabase Auth로 로그인하고 admin_users에 등록된 계정만 전체 조회 가능

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users (id) on delete cascade
);
alter table public.admin_users enable row level security;
-- admin_users에는 정책을 두지 않는다: 대시보드(SQL Editor)에서만 관리
revoke all on table public.admin_users from anon, authenticated;

alter table public.signups enable row level security;

do $$
declare p record;
begin
  for p in select policyname from pg_policies where schemaname = 'public' and tablename = 'signups' loop
    execute format('drop policy %I on public.signups', p.policyname);
  end loop;
end $$;

create policy "anyone can sign up" on public.signups
  for insert to anon, authenticated
  with check (true);

-- 익명 insert로 임의의 값·과도한 길이가 들어오지 않도록 제한한다.
-- 허용 목록은 landing/index.html 신청 폼의 체크박스 값(land_owner/searching/in_progress/professional)과 일치해야 하며,
-- 예전 폼에서 쓰던 값(site_searching 등)은 기존 행 호환을 위해 함께 허용한다.
-- 같은 값 반복으로 배열을 무한정 키우지 못하도록 원소 수를 8개 이하로 제한한다.
-- not valid: 기존 행은 검사하지 않고 새 insert/update부터 적용한다(기존 행 정리 후 validate constraint 가능).
alter table public.signups drop constraint if exists signups_interests_allowlist;
alter table public.signups add constraint signups_interests_allowlist
  check (interests is null or (
    cardinality(interests) <= 8 and interests <@ array[
      'land_owner','searching','in_progress','professional',
      'site_searching','multi_project','nationwide','direct'
    ]::text[]
  )) not valid;

alter table public.signups drop constraint if exists signups_text_len;
alter table public.signups add constraint signups_text_len
  check (
    coalesce(char_length(name), 0)  <= 100 and
    coalesce(char_length(email), 0) <= 254 and
    coalesce(char_length(phone), 0) <= 30  and
    coalesce(char_length(pain), 0)  <= 2000
  ) not valid;

-- 관리자 판별은 security definer 함수로 한다.
-- admin_users는 anon/authenticated 권한을 회수해 정책에서 직접 조회하면 permission denied가 나고,
-- 정책 안의 서브쿼리는 호출자 권한·RLS로 평가되면 default-deny(항상 false)가 되기 때문이다.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$ select exists (select 1 from public.admin_users a where a.user_id = (select auth.uid())) $$;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

drop policy if exists "admins can read signups" on public.signups;
create policy "admins can read signups" on public.signups
  for select to authenticated
  using (public.is_admin());

create or replace function public.signup_count()
returns bigint
language sql
stable
security definer
set search_path = ''
as $$ select count(*) from public.signups $$;

revoke all on function public.signup_count() from public;
grant execute on function public.signup_count() to anon, authenticated;
