-- =====================================================================
-- Nöron Makale Takip Arayüzü — Supabase şeması
-- Supabase panelinde: SQL Editor → New query → bu dosyanın tamamını
-- yapıştır → Run. Tek seferde çalıştırılmak üzere yazılmıştır.
-- =====================================================================

-- Admin e-postası ve başlangıç rolleri bu dosyada DEĞİL, supabase/roles.local.sql
-- dosyasında tanımlanır (örnek: supabase/roles.example.sql). Bu dosyadan sonra çalıştır.

create schema if not exists private;

-- ---------------------------------------------------------------------
-- Tipler
-- ---------------------------------------------------------------------
do $$ begin
  create type public.app_role as enum
    ('admin', 'researcher', 'primary_editor', 'secondary_editor', 'reviewer');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.article_status as enum (
    'draft',                 -- PDF bekleniyor
    'editor1_review',        -- Birincil Editör onayı bekleniyor
    'editor2_review',        -- İkincil Editör onayı bekleniyor
    'editor_revision',       -- Editörden revizyon istendi (yazarda)
    'reviewer_assignment',   -- Hakem ataması bekleniyor
    'under_review',          -- Hakem değerlendirmesinde
    'reviewer_revision',     -- Hakemden revizyon istendi (yazarda)
    'submit_window',         -- 24 saatlik submit izni açık
    'submit_expired',        -- Submit izni süresi doldu
    'submit_declared',       -- Yazar gönderim bildirimi yaptı
    'submitted',             -- Submitlenmiştir (global)
    'journal_revision',      -- Dergiden revize geldi (yazarda)
    'journal_revision_done', -- Dergi revizyonu tamamlandı
    'journal_rejected',      -- Dergiden red geldi
    'rework',                -- Yeni dergi için düzenleniyor (yazarda)
    'accepted',              -- Kabul Edilmiştir
    'archived'               -- Arşivlendi
  );
exception when duplicate_object then null; end $$;

-- ---------------------------------------------------------------------
-- Tablolar
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.user_roles (
  user_id uuid not null references public.profiles(id) on delete cascade,
  role public.app_role not null,
  created_at timestamptz not null default now(),
  primary key (user_id, role)
);

-- Henüz kayıt olmamış kişilere e-posta ile önceden rol atama
create table if not exists public.role_invites (
  email text not null,
  role public.app_role not null,
  created_at timestamptz not null default now(),
  primary key (email, role)
);

create table if not exists public.articles (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  abstract text not null,
  owner_id uuid not null references public.profiles(id),
  status public.article_status not null default 'draft',
  round int not null default 1,
  review_days int not null default 7,
  review_deadline timestamptz,
  review_overdue_notified boolean not null default false,
  submit_deadline timestamptz,
  journal_name text,
  journal_deadline timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.article_authors (
  article_id uuid not null references public.articles(id) on delete cascade,
  position int not null check (position >= 1),
  user_id uuid references public.profiles(id),
  name text not null,
  primary key (article_id, position)
);

create table if not exists public.article_files (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.articles(id) on delete cascade,
  kind text not null check (kind in
    ('manuscript', 'editor_note', 'reviewer_file', 'journal_file', 'response')),
  path text not null,
  file_name text not null,
  uploaded_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create table if not exists public.article_events (
  id bigint generated always as identity primary key,
  article_id uuid not null references public.articles(id) on delete cascade,
  actor_id uuid references public.profiles(id),
  action text not null,
  note text,
  created_at timestamptz not null default now()
);

create table if not exists public.reviewer_assignments (
  article_id uuid not null references public.articles(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id),
  decision text check (decision in ('approve', 'revision')),
  note text,
  decided_at timestamptz,
  assigned_at timestamptz not null default now(),
  primary key (article_id, reviewer_id)
);

create table if not exists public.submission_checklists (
  id bigint generated always as identity primary key,
  article_id uuid not null references public.articles(id) on delete cascade,
  user_id uuid not null references public.profiles(id),
  items jsonb not null,
  journal_name text,
  created_at timestamptz not null default now()
);

create table if not exists public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  article_id uuid references public.articles(id) on delete cascade,
  message text not null,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

create index if not exists notifications_user_idx on public.notifications (user_id, is_read);
create index if not exists events_article_idx on public.article_events (article_id);
create index if not exists files_article_idx on public.article_files (article_id);

-- ---------------------------------------------------------------------
-- Yardımcı fonksiyonlar (RLS içinde kullanılır)
-- ---------------------------------------------------------------------
create or replace function private.admin_email() returns text
language sql stable as $$ select 'admin@example.com'::text $$;  -- roles.local.sql ile değiştirilir

create or replace function public.has_role(r public.app_role) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.user_roles where user_id = auth.uid() and role = r)
$$;

create or replace function public.is_editor() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.user_roles
                 where user_id = auth.uid()
                   and role in ('primary_editor', 'secondary_editor', 'admin'))
$$;

create or replace function public.is_article_author(aid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.articles where id = aid and owner_id = auth.uid())
      or exists (select 1 from public.article_authors where article_id = aid and user_id = auth.uid())
$$;

create or replace function public.is_article_reviewer(aid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.reviewer_assignments
                 where article_id = aid and reviewer_id = auth.uid())
$$;

create or replace function public.can_view_article(aid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_editor() or public.is_article_author(aid) or public.is_article_reviewer(aid)
$$;

-- ---------------------------------------------------------------------
-- İç yardımcılar (private şeması API'ye açık değildir)
-- ---------------------------------------------------------------------
create or replace function private.author_ids(aid uuid) returns uuid[]
language sql stable security definer set search_path = public as $$
  select array(
    select owner_id from public.articles where id = aid
    union
    select user_id from public.article_authors where article_id = aid and user_id is not null)
$$;

create or replace function private.role_ids(roles public.app_role[]) returns uuid[]
language sql stable security definer set search_path = public as $$
  select array(select distinct user_id from public.user_roles where role = any(roles))
$$;

create or replace function private.notify(uids uuid[], aid uuid, msg text) returns void
language sql security definer set search_path = public as $$
  insert into public.notifications (user_id, article_id, message)
  select distinct u, aid, msg from unnest(uids) as u
  where u is not null and u is distinct from auth.uid()
$$;

create or replace function private.log(aid uuid, act text, note text default null) returns void
language sql security definer set search_path = public as $$
  insert into public.article_events (article_id, actor_id, action, note)
  values (aid, auth.uid(), act, nullif(trim(coalesce(note, '')), ''))
$$;

create or replace function private.title_of(aid uuid) returns text
language sql stable security definer set search_path = public as $$
  select '"' || title || '"' from public.articles where id = aid
$$;

create or replace function private.get_article(aid uuid) returns public.articles
language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  select * into a from public.articles where id = aid for update;
  if not found then raise exception 'Makale bulunamadı.'; end if;
  return a;
end $$;

create or replace function private.open_submit_window(aid uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.articles
     set status = 'submit_window', submit_deadline = now() + interval '24 hours', updated_at = now()
   where id = aid;
  perform private.log(aid, 'Submit izni açıldı (24 saat)');
  perform private.notify(private.author_ids(aid), aid,
    private.title_of(aid) || ' için 24 saatlik submit izni açıldı. Kontrol listesini onaylayarak gönderim bildirimini yapın.');
end $$;

-- Hakem sonuçlarını değerlendirir
create or replace function private.evaluate_review(aid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  n_approve int; n_revision int; n_pending int;
begin
  select * into a from public.articles where id = aid;
  if a.status <> 'under_review' then return; end if;

  select count(*) filter (where decision = 'approve'),
         count(*) filter (where decision = 'revision'),
         count(*) filter (where decision is null)
    into n_approve, n_revision, n_pending
    from public.reviewer_assignments where article_id = aid;

  if n_approve >= 3 then
    perform private.log(aid, '3 hakem onayladı');
    perform private.open_submit_window(aid);
  elsif n_pending = 0 or now() > a.review_deadline then
    if n_revision > 0 then
      update public.articles set status = 'reviewer_revision', updated_at = now() where id = aid;
      perform private.log(aid, 'Hakemlerden revizyon talebi geldi');
      perform private.notify(private.author_ids(aid), aid,
        private.title_of(aid) || ' için hakemlerden revizyon talebi geldi.');
    elsif n_approve >= 2 and now() > a.review_deadline then
      perform private.log(aid, 'Süre doldu, 2 hakem onayı yeterli görüldü');
      perform private.open_submit_window(aid);
    elsif now() > a.review_deadline and not a.review_overdue_notified then
      update public.articles set review_overdue_notified = true where id = aid;
      perform private.log(aid, 'Hakem süresi doldu, yeterli onay yok');
      perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]), aid,
        private.title_of(aid) || ' için hakem süresi doldu ancak yeterli onay yok. Süreyi uzatabilirsiniz.');
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Yeni kullanıcı tetikleyicisi
-- ---------------------------------------------------------------------
create or replace function private.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, full_name)
  values (new.id, lower(new.email), coalesce(new.raw_user_meta_data->>'full_name', ''));

  insert into public.user_roles (user_id, role) values (new.id, 'researcher');

  insert into public.user_roles (user_id, role)
  select new.id, role from public.role_invites where email = lower(new.email)
  on conflict do nothing;
  delete from public.role_invites where email = lower(new.email);

  if lower(new.email) = private.admin_email() then
    insert into public.user_roles (user_id, role) values (new.id, 'admin') on conflict do nothing;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

-- ---------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.role_invites enable row level security;
alter table public.articles enable row level security;
alter table public.article_authors enable row level security;
alter table public.article_files enable row level security;
alter table public.article_events enable row level security;
alter table public.reviewer_assignments enable row level security;
alter table public.submission_checklists enable row level security;
alter table public.notifications enable row level security;

drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles for select to authenticated using (true);
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "roles read" on public.user_roles;
create policy "roles read" on public.user_roles for select to authenticated using (true);
drop policy if exists "roles admin insert" on public.user_roles;
create policy "roles admin insert" on public.user_roles for insert to authenticated
  with check (public.has_role('admin'));
drop policy if exists "roles admin delete" on public.user_roles;
create policy "roles admin delete" on public.user_roles for delete to authenticated
  using (public.has_role('admin') and not (user_id = auth.uid() and role = 'admin') and role <> 'researcher');

drop policy if exists "invites admin" on public.role_invites;
create policy "invites admin" on public.role_invites for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

drop policy if exists "articles read" on public.articles;
create policy "articles read" on public.articles for select to authenticated
  using (public.can_view_article(id));

drop policy if exists "authors read" on public.article_authors;
create policy "authors read" on public.article_authors for select to authenticated
  using (public.can_view_article(article_id));

drop policy if exists "files read" on public.article_files;
create policy "files read" on public.article_files for select to authenticated
  using (public.can_view_article(article_id));

drop policy if exists "events read" on public.article_events;
create policy "events read" on public.article_events for select to authenticated
  using (public.can_view_article(article_id));

-- Hakemler birbirinin kararını görmez; yazar ve editörler hepsini görür
drop policy if exists "assignments read" on public.reviewer_assignments;
create policy "assignments read" on public.reviewer_assignments for select to authenticated
  using (reviewer_id = auth.uid() or public.is_editor() or public.is_article_author(article_id));

drop policy if exists "checklists read" on public.submission_checklists;
create policy "checklists read" on public.submission_checklists for select to authenticated
  using (public.can_view_article(article_id));

drop policy if exists "notifications own" on public.notifications;
create policy "notifications own" on public.notifications for select to authenticated
  using (user_id = auth.uid());
drop policy if exists "notifications mark read" on public.notifications;
create policy "notifications mark read" on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ---------------------------------------------------------------------
-- Dosya depolama (özel bucket, makale klasörü: <makale_id>/<dosya>)
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('articles', 'articles', false, 52428800)
on conflict (id) do nothing;

drop policy if exists "article files read" on storage.objects;
create policy "article files read" on storage.objects for select to authenticated
  using (bucket_id = 'articles'
         and public.can_view_article(((storage.foldername(name))[1])::uuid));

drop policy if exists "article files upload" on storage.objects;
create policy "article files upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'articles'
              and public.can_view_article(((storage.foldername(name))[1])::uuid));

-- =====================================================================
-- İŞ AKIŞI FONKSİYONLARI (uygulama bunları çağırır)
-- =====================================================================

-- Yeni makale (taslak). PDF yüklendikten sonra author_submit çağrılır.
create or replace function public.create_article(p_title text, p_abstract text, p_authors jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare aid uuid; au jsonb;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısınız.'; end if;
  if coalesce(trim(p_title), '') = '' or coalesce(trim(p_abstract), '') = '' then
    raise exception 'Başlık ve abstract zorunludur.';
  end if;
  if jsonb_array_length(coalesce(p_authors, '[]')) = 0 then
    raise exception 'En az 1. yazar girilmelidir.';
  end if;

  insert into public.articles (title, abstract, owner_id)
  values (trim(p_title), trim(p_abstract), auth.uid()) returning id into aid;

  for au in select * from jsonb_array_elements(p_authors) loop
    insert into public.article_authors (article_id, position, user_id, name)
    values (aid, (au->>'position')::int, nullif(au->>'user_id', '')::uuid, au->>'name');
  end loop;

  if not exists (select 1 from public.article_authors where article_id = aid and position = 1) then
    raise exception '1. yazar zorunludur.';
  end if;

  perform private.log(aid, 'Makale oluşturuldu');
  return aid;
end $$;

-- Dosya kaydı (dosya önce storage'a yüklenir)
create or replace function public.add_file(p_article uuid, p_kind text, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare fid uuid;
begin
  if split_part(p_path, '/', 1) <> p_article::text then raise exception 'Geçersiz dosya yolu.'; end if;
  if p_kind in ('manuscript', 'response') and not public.is_article_author(p_article) then
    raise exception 'Bu dosyayı yalnızca yazarlar yükleyebilir.';
  elsif p_kind in ('editor_note', 'journal_file')
        and not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu dosyayı yalnızca editörler yükleyebilir.';
  elsif p_kind = 'reviewer_file' and not public.is_article_reviewer(p_article) then
    raise exception 'Bu dosyayı yalnızca atanmış hakemler yükleyebilir.';
  end if;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by)
  values (p_article, p_kind, p_path, p_name, auth.uid()) returning id into fid;
  return fid;
end $$;

-- Yazar: makaleyi (yeniden) gönderir
create or replace function public.author_submit(p_article uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Yalnızca yazarlar gönderebilir.'; end if;
  if not exists (select 1 from public.article_files where article_id = p_article and kind = 'manuscript') then
    raise exception 'Önce derlenmiş PDF yüklenmelidir.';
  end if;

  if a.status in ('draft', 'editor_revision') then
    update public.articles set status = 'editor1_review', updated_at = now() where id = p_article;
    perform private.log(p_article,
      case when a.status = 'draft' then 'Birincil Editöre gönderildi' else 'Revizyon sonrası Birincil Editöre gönderildi' end,
      p_note);
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' Birincil Editör onayınızı bekliyor.');

  elsif a.status = 'reviewer_revision' then
    update public.reviewer_assignments
       set decision = null, note = null, decided_at = null
     where article_id = p_article;
    update public.articles
       set status = 'under_review', round = round + 1, review_overdue_notified = false,
           review_deadline = now() + make_interval(days => review_days), updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Hakem revizyonu sonrası hakemlere yeniden gönderildi', p_note);
    perform private.notify(array(select reviewer_id from public.reviewer_assignments where article_id = p_article),
      p_article, private.title_of(p_article) || ' revize edildi, yeniden değerlendirmeniz bekleniyor.');

  elsif a.status = 'rework' then
    perform private.log(p_article, 'Yeni dergi için düzenleme tamamlandı', p_note);
    perform private.open_submit_window(p_article);

  elsif a.status = 'journal_revision' then
    update public.articles set status = 'journal_revision_done', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Dergi revizyonu tamamlandı', p_note);
    perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' için dergi revizyonu tamamlandı.');
  else
    raise exception 'Makale bu aşamada gönderilemez.';
  end if;
end $$;

-- Editör onayı / revizyon (Birincil → İkincil)
create or replace function public.editor_decide(p_article uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; stage text;
begin
  a := private.get_article(p_article);
  if public.is_article_author(p_article) then raise exception 'Kendi makalenizde editör olarak işlem yapamazsınız.'; end if;

  if a.status = 'editor1_review' then
    if not public.has_role('primary_editor') then raise exception 'Bu aşama Birincil Editör yetkisi gerektirir.'; end if;
    stage := 'Birincil Editör';
  elsif a.status = 'editor2_review' then
    if not public.has_role('secondary_editor') then raise exception 'Bu aşama İkincil Editör yetkisi gerektirir.'; end if;
    stage := 'İkincil Editör';
  else
    raise exception 'Makale editör onayı aşamasında değil.';
  end if;

  if not p_approve then
    if coalesce(trim(p_note), '') = '' then raise exception 'Revizyon notu zorunludur.'; end if;
    update public.articles set status = 'editor_revision', updated_at = now() where id = p_article;
    perform private.log(p_article, stage || ' revizyon istedi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için ' || stage || ' revizyon istedi.');
  elsif a.status = 'editor1_review' then
    update public.articles set status = 'editor2_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Birincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['secondary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' İkincil Editör onayınızı bekliyor.');
  else
    update public.articles set status = 'reviewer_assignment', updated_at = now() where id = p_article;
    perform private.log(p_article, 'İkincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' iki editörden de onay aldı, hakem ataması bekleniyor.');
  end if;
end $$;

-- 3 hakem ata
create or replace function public.assign_reviewers(p_article uuid, p_reviewers uuid[], p_days int)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; r uuid;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Hakem atamasını editörler yapar.';
  end if;
  if a.status <> 'reviewer_assignment' then raise exception 'Makale hakem ataması aşamasında değil.'; end if;
  if (select count(distinct x) from unnest(p_reviewers) x) <> 3 then raise exception 'Tam olarak 3 farklı hakem seçilmelidir.'; end if;
  if p_days is null or p_days < 1 then raise exception 'Değerlendirme süresi en az 1 gün olmalıdır.'; end if;

  foreach r in array p_reviewers loop
    if not exists (select 1 from public.user_roles where user_id = r and role = 'reviewer') then
      raise exception 'Seçilen kişilerden biri Hakem rolüne sahip değil.';
    end if;
    if r = any(private.author_ids(p_article)) then
      raise exception 'Makalenin yazarı hakem olarak atanamaz.';
    end if;
  end loop;

  delete from public.reviewer_assignments where article_id = p_article;
  insert into public.reviewer_assignments (article_id, reviewer_id)
  select p_article, x from unnest(p_reviewers) x;

  update public.articles
     set status = 'under_review', review_days = p_days, review_overdue_notified = false,
         review_deadline = now() + make_interval(days => p_days), updated_at = now()
   where id = p_article;
  perform private.log(p_article, '3 hakem atandı (' || p_days || ' gün süre)');
  perform private.notify(p_reviewers, p_article,
    private.title_of(p_article) || ' size hakem olarak atandı. Süre: ' || p_days || ' gün.');
end $$;

-- Editör: hakem süresini uzat
create or replace function public.extend_review(p_article uuid, p_days int)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Yalnızca editörler süre uzatabilir.';
  end if;
  if a.status <> 'under_review' then raise exception 'Makale hakem değerlendirmesinde değil.'; end if;
  update public.articles
     set review_deadline = greatest(review_deadline, now()) + make_interval(days => p_days),
         review_overdue_notified = false, updated_at = now()
   where id = p_article;
  perform private.log(p_article, 'Hakem süresi ' || p_days || ' gün uzatıldı');
  perform private.notify(array(select reviewer_id from public.reviewer_assignments
                               where article_id = p_article and decision is null),
    p_article, private.title_of(p_article) || ' için değerlendirme süreniz ' || p_days || ' gün uzatıldı.');
end $$;

-- Hakem kararı
create or replace function public.reviewer_decide(p_article uuid, p_decision text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.is_article_reviewer(p_article) then raise exception 'Bu makalenin hakemi değilsiniz.'; end if;
  if a.status <> 'under_review' then raise exception 'Makale değerlendirme aşamasında değil.'; end if;
  if p_decision not in ('approve', 'revision') then raise exception 'Geçersiz karar.'; end if;
  if p_decision = 'revision' and coalesce(trim(p_note), '') = '' then raise exception 'Revizyon notu zorunludur.'; end if;
  if a.review_deadline < now() then raise exception 'Değerlendirme süresi doldu.'; end if;

  update public.reviewer_assignments
     set decision = p_decision, note = nullif(trim(coalesce(p_note, '')), ''), decided_at = now()
   where article_id = p_article and reviewer_id = auth.uid() and decision is null;
  if not found then raise exception 'Bu tur için kararınızı zaten verdiniz.'; end if;

  perform private.log(p_article,
    case when p_decision = 'approve' then 'Bir hakem onayladı' else 'Bir hakem revizyon istedi' end);
  perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
    p_article, private.title_of(p_article) || ': bir hakem değerlendirmesini tamamladı.');
  perform private.evaluate_review(p_article);
end $$;

-- Süre kontrolü (uygulama açıldıkça çağrılır)
create or replace function public.check_deadlines()
returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from public.articles
           where status = 'under_review' and review_deadline < now() and not review_overdue_notified
  loop
    perform private.evaluate_review(r.id);
  end loop;

  for r in select id from public.articles where status = 'submit_window' and submit_deadline < now()
  loop
    update public.articles set status = 'submit_expired', updated_at = now() where id = r.id;
    perform private.log(r.id, '24 saatlik submit izni süresi doldu');
    perform private.notify(private.author_ids(r.id) || private.role_ids(array['primary_editor']::public.app_role[]),
      r.id, private.title_of(r.id) || ' için submit izni süresi doldu.');
  end loop;
end $$;

-- Yazar: 5 maddelik kontrol listesiyle gönderim bildirimi
create or replace function public.declare_submission(p_article uuid, p_items jsonb, p_journal text)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; k text;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Yalnızca yazarlar gönderim bildirimi yapabilir.'; end if;
  if a.status <> 'submit_window' then raise exception 'Submit izni açık değil.'; end if;
  if a.submit_deadline < now() then raise exception '24 saatlik submit izni süresi doldu.'; end if;
  foreach k in array array['compiled','author_order','corresponding','journal_format','references'] loop
    if coalesce((p_items->>k)::boolean, false) is not true then
      raise exception 'Kontrol listesindeki tüm maddeler onaylanmalıdır.';
    end if;
  end loop;
  if coalesce(trim(p_journal), '') = '' then raise exception 'Hedef dergi adı zorunludur.'; end if;

  insert into public.submission_checklists (article_id, user_id, items, journal_name)
  values (p_article, auth.uid(), p_items, trim(p_journal));
  update public.articles set status = 'submit_declared', journal_name = trim(p_journal), updated_at = now()
   where id = p_article;
  perform private.log(p_article, 'Yazar gönderim bildirimi yaptı (' || trim(p_journal) || ')');
  perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
    p_article, private.title_of(p_article) || ' için yazar gönderim bildirimi yaptı: ' || trim(p_journal));
end $$;

-- Birincil Editör: süresi dolan submit iznini yeniden aç
create or replace function public.reopen_submit_window(p_article uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then raise exception 'Bu işlem Birincil Editör yetkisi gerektirir.'; end if;
  if a.status <> 'submit_expired' then raise exception 'Submit izni süresi dolmuş değil.'; end if;
  perform private.open_submit_window(p_article);
end $$;

-- Birincil Editör: global durumlar (Submitlenmiştir / Kabul Edilmiştir)
create or replace function public.set_global_status(p_article uuid, p_status text, p_journal text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then
    raise exception 'Global durumu yalnızca Birincil Editör değiştirebilir.';
  end if;

  if p_status = 'submitted' then
    if a.status not in ('submit_declared', 'journal_revision_done') then
      raise exception 'Makale bu aşamada Submitlenmiştir yapılamaz.';
    end if;
    update public.articles
       set status = 'submitted', journal_name = coalesce(nullif(trim(p_journal), ''), journal_name),
           journal_deadline = null, updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Durum: Submitlenmiştir');
    perform private.notify(private.author_ids(p_article) || private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' dergiye submitlenmiştir.');
  elsif p_status = 'accepted' then
    if a.status <> 'submitted' then raise exception 'Yalnızca submitlenmiş makale kabul edilebilir.'; end if;
    update public.articles set status = 'accepted', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Durum: Kabul Edilmiştir');
    perform private.notify(private.author_ids(p_article) || private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article, 'Tebrikler! ' || private.title_of(p_article) || ' dergi tarafından kabul edilmiştir.');
  else
    raise exception 'Geçersiz durum.';
  end if;
end $$;

-- Editörler: dergiden revize / red
create or replace function public.journal_response(p_article uuid, p_kind text, p_note text, p_deadline timestamptz default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu işlemi editörler yapabilir.';
  end if;
  if a.status <> 'submitted' then raise exception 'Makale submitlenmiş durumda değil.'; end if;

  if p_kind = 'revision' then
    if p_deadline is null or p_deadline < now() then raise exception 'Geçerli bir revizyon son tarihi girilmelidir.'; end if;
    update public.articles set status = 'journal_revision', journal_deadline = p_deadline, updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Dergiden revize geldi (son tarih: ' || to_char(p_deadline at time zone 'Europe/Istanbul', 'DD.MM.YYYY HH24:MI') || ')', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için dergiden revize geldi. Hakem dosyalarını ve son tarihi kontrol edin.');
  elsif p_kind = 'rejected' then
    update public.articles set status = 'journal_rejected', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Dergiden red geldi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için dergiden red geldi.');
  else
    raise exception 'Geçersiz işlem.';
  end if;
end $$;

-- Editörler: red sonrası yeni dergi için düzenleme veya arşiv
create or replace function public.after_rejection(p_article uuid, p_action text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu işlemi editörler yapabilir.';
  end if;
  if a.status <> 'journal_rejected' then raise exception 'Makale red durumunda değil.'; end if;

  if p_action = 'rework' then
    update public.articles set status = 'rework', journal_name = null, updated_at = now() where id = p_article;
    perform private.log(p_article, 'Yeni dergi için düzenleme istendi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' yeni bir dergi için düzenlenecek. Notları kontrol edin.');
  elsif p_action = 'archive' then
    update public.articles set status = 'archived', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Makale arşivlendi', p_note);
    perform private.notify(private.author_ids(p_article), p_article, private.title_of(p_article) || ' arşivlendi.');
  else
    raise exception 'Geçersiz işlem.';
  end if;
end $$;

-- Editörler: dosya/not paylaşımı (herhangi bir aşamada yazara not iletmek için)
create or replace function public.editor_share(p_article uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu işlemi editörler yapabilir.';
  end if;
  perform private.log(p_article, 'Editör dosya/not paylaştı', p_note);
  perform private.notify(private.author_ids(p_article), p_article,
    private.title_of(p_article) || ' için editörden yeni dosya/not paylaşıldı.');
end $$;

-- ---------------------------------------------------------------------
-- Yetkiler: iç fonksiyonlar dışarıya kapalı, anonim kullanıcı hiçbir şey çalıştıramaz
-- ---------------------------------------------------------------------
revoke all on schema private from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;

revoke execute on function
  public.create_article(text, text, jsonb),
  public.add_file(uuid, text, text, text),
  public.author_submit(uuid, text),
  public.editor_decide(uuid, boolean, text),
  public.assign_reviewers(uuid, uuid[], int),
  public.extend_review(uuid, int),
  public.reviewer_decide(uuid, text, text),
  public.check_deadlines(),
  public.declare_submission(uuid, jsonb, text),
  public.reopen_submit_window(uuid),
  public.set_global_status(uuid, text, text),
  public.journal_response(uuid, text, text, timestamptz),
  public.after_rejection(uuid, text, text),
  public.editor_share(uuid, text)
from public, anon;

grant execute on function
  public.create_article(text, text, jsonb),
  public.add_file(uuid, text, text, text),
  public.author_submit(uuid, text),
  public.editor_decide(uuid, boolean, text),
  public.assign_reviewers(uuid, uuid[], int),
  public.extend_review(uuid, int),
  public.reviewer_decide(uuid, text, text),
  public.check_deadlines(),
  public.declare_submission(uuid, jsonb, text),
  public.reopen_submit_window(uuid),
  public.set_global_status(uuid, text, text),
  public.journal_response(uuid, text, text, timestamptz),
  public.after_rejection(uuid, text, text),
  public.editor_share(uuid, text)
to authenticated;

-- Doğrudan tablo yazımı kapalı; tüm değişiklikler yukarıdaki fonksiyonlarla yapılır
revoke insert, update, delete on public.articles, public.article_authors, public.article_files,
  public.article_events, public.reviewer_assignments, public.submission_checklists
from anon, authenticated;
revoke insert, update, delete on public.notifications from anon, authenticated;
grant update (is_read) on public.notifications to authenticated;
revoke insert, update, delete on public.profiles from anon, authenticated;
grant update (full_name) on public.profiles to authenticated;
revoke all on all tables in schema public from anon;

-- Kayıt tetikleyicisinin çalışabilmesi için
grant usage on schema private to supabase_auth_admin;
grant execute on function private.handle_new_user() to supabase_auth_admin;

-- E-posta değişiminde profil ve rolleri güncelle
create or replace function private.handle_user_email_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.profiles set email = lower(new.email) where id = new.id;

  insert into public.user_roles (user_id, role)
  select new.id, role from public.role_invites where email = lower(new.email)
  on conflict do nothing;
  delete from public.role_invites where email = lower(new.email);

  if lower(new.email) = private.admin_email() then
    insert into public.user_roles (user_id, role) values (new.id, 'admin') on conflict do nothing;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_email_changed on auth.users;
create trigger on_auth_user_email_changed
  after update of email on auth.users
  for each row when (old.email is distinct from new.email)
  execute function private.handle_user_email_change();

revoke execute on function private.handle_user_email_change() from public, anon, authenticated;
grant execute on function private.handle_user_email_change() to supabase_auth_admin;

-- =====================================================================
-- (Güncelleme 003: edu.tr, düzenleme, silme, bildirim e-postaları)
-- =====================================================================
create extension if not exists pg_net;

-- Sitenin adresi (bildirim e-postası servisi burada çalışır)
create or replace function private.app_url() returns text
language sql immutable as $$ select 'https://noron-makale-takip.vercel.app'::text $$;

-- ---------------------------------------------------------------------
-- 1) Yalnızca edu.tr
-- ---------------------------------------------------------------------
create or replace function private.enforce_edu_email() returns trigger
language plpgsql as $$
begin
  if new.email is not null and lower(new.email) !~ '\.edu\.tr$' then
    raise exception 'Yalnızca edu.tr uzantılı e-posta adresleri kullanılabilir.';
  end if;
  if coalesce(new.email_change, '') <> '' and lower(new.email_change) !~ '\.edu\.tr$' then
    raise exception 'Yalnızca edu.tr uzantılı e-posta adresleri kullanılabilir.';
  end if;
  return new;
end $$;

drop trigger if exists enforce_edu_email on auth.users;
create trigger enforce_edu_email
  before insert or update of email, email_change on auth.users
  for each row execute function private.enforce_edu_email();

grant execute on function private.enforce_edu_email() to supabase_auth_admin;

-- ---------------------------------------------------------------------
-- 2) Yazar düzenlemesi
-- ---------------------------------------------------------------------
create or replace function private.author_editable(s public.article_status) returns boolean
language sql immutable as $$
  select s in ('draft', 'editor1_review', 'editor_revision', 'reviewer_revision', 'rework', 'journal_revision')
$$;

create or replace function public.update_article(p_article uuid, p_title text, p_abstract text, p_authors jsonb, p_pdf_changed boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; au jsonb;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Makaleyi yalnızca yazarları düzenleyebilir.'; end if;
  if not private.author_editable(a.status) then
    raise exception 'Makale bu aşamada düzenlenemez. Değişiklik için revizyon beklenmelidir.';
  end if;
  if coalesce(trim(p_title), '') = '' or coalesce(trim(p_abstract), '') = '' then
    raise exception 'Başlık ve abstract zorunludur.';
  end if;
  if jsonb_array_length(coalesce(p_authors, '[]')) = 0 then raise exception 'En az bir yazar girilmelidir.'; end if;

  update public.articles set title = trim(p_title), abstract = trim(p_abstract), updated_at = now() where id = p_article;
  delete from public.article_authors where article_id = p_article;
  for au in select * from jsonb_array_elements(p_authors) loop
    insert into public.article_authors (article_id, position, user_id, name)
    values (p_article, (au->>'position')::int, nullif(au->>'user_id', '')::uuid, au->>'name');
  end loop;
  if not exists (select 1 from public.article_authors where article_id = p_article and position = 1) then
    raise exception '1. yazar zorunludur.';
  end if;

  perform private.log(p_article, case when p_pdf_changed then 'Yazar makaleyi düzenledi (PDF güncellendi)' else 'Yazar makale bilgilerini düzenledi' end);
  if a.status = 'editor1_review' then
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' yazar tarafından düzenlendi.');
  end if;
end $$;

-- Makale PDF'i yalnızca düzenlenebilir aşamalarda yüklenebilir
create or replace function public.add_file(p_article uuid, p_kind text, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare fid uuid; st public.article_status;
begin
  if split_part(p_path, '/', 1) <> p_article::text then raise exception 'Geçersiz dosya yolu.'; end if;
  select status into st from public.articles where id = p_article;
  if not found then raise exception 'Makale bulunamadı.'; end if;

  if p_kind in ('manuscript', 'response') and not public.is_article_author(p_article) then
    raise exception 'Bu dosyayı yalnızca yazarlar yükleyebilir.';
  elsif p_kind = 'manuscript' and not private.author_editable(st) then
    raise exception 'Makale PDF''i bu aşamada değiştirilemez.';
  elsif p_kind in ('editor_note', 'journal_file')
        and not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu dosyayı yalnızca editörler yükleyebilir.';
  elsif p_kind = 'reviewer_file' and not public.is_article_reviewer(p_article) then
    raise exception 'Bu dosyayı yalnızca atanmış hakemler yükleyebilir.';
  end if;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by)
  values (p_article, p_kind, p_path, p_name, auth.uid()) returning id into fid;
  return fid;
end $$;

-- ---------------------------------------------------------------------
-- 3) Silme (yalnızca Birincil Editör, kalıcı)
--    Dosyalar uygulama tarafından Storage API ile önce silinir.
-- ---------------------------------------------------------------------
create or replace function public.delete_article(p_article uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; authors uuid[];
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then raise exception 'Makaleyi yalnızca Birincil Editör silebilir.'; end if;
  authors := private.author_ids(p_article);
  delete from public.articles where id = p_article;
  perform private.notify(authors, null, '"' || a.title || '" başlıklı makale Birincil Editör tarafından silindi.');
end $$;

drop policy if exists "article files delete" on storage.objects;
create policy "article files delete" on storage.objects for delete to authenticated
  using (bucket_id = 'articles' and public.has_role('primary_editor'));

-- ---------------------------------------------------------------------
-- 4) Bildirim e-postaları
--    Her yeni bildirimde /api/notify adresine yalnızca {id, token} gönderilir.
--    Servis, içeriği claim_notification_email ile (token eşleşirse, bir kez) alır.
-- ---------------------------------------------------------------------
alter table public.notifications add column if not exists email_token uuid not null default gen_random_uuid();
alter table public.notifications add column if not exists emailed_at timestamptz;

create or replace function private.queue_notification_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin
    perform net.http_post(
      url := private.app_url() || '/api/notify',
      body := jsonb_build_object('id', new.id, 'token', new.email_token),
      headers := '{"Content-Type": "application/json"}'::jsonb
    );
  exception when others then
    -- e-posta kuyruğu hata verirse site içi bildirim yine de kaydedilir
    null;
  end;
  return new;
end $$;

drop trigger if exists notification_email on public.notifications;
create trigger notification_email
  after insert on public.notifications
  for each row execute function private.queue_notification_email();

create or replace function public.claim_notification_email(p_id bigint, p_token uuid)
returns table (email text, full_name text, message text, article_id uuid, article_title text)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  return query
  with n as (
    update public.notifications
       set emailed_at = now()
     where id = p_id and email_token = p_token and emailed_at is null
    returning notifications.user_id, notifications.message, notifications.article_id
  )
  select p.email, p.full_name, n.message, n.article_id, a.title
    from n join public.profiles p on p.id = n.user_id
    left join public.articles a on a.id = n.article_id;
end $$;

revoke execute on function public.claim_notification_email(bigint, uuid) from public;
grant execute on function public.claim_notification_email(bigint, uuid) to anon, authenticated;

revoke execute on function public.update_article(uuid, text, text, jsonb, boolean), public.delete_article(uuid) from public, anon;
grant execute on function public.update_article(uuid, text, text, jsonb, boolean), public.delete_article(uuid) to authenticated;
revoke all on schema private from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;
grant usage on schema private to supabase_auth_admin;
grant execute on function private.handle_new_user(), private.handle_user_email_change(), private.enforce_edu_email() to supabase_auth_admin;

-- =====================================================================
-- 004: Gönderim öncesi kontrol listesi, Yazar Bilgileri, Makale Listesi, dergi bilgileri
-- Supabase SQL Editor'de çalıştırın (tekrar çalıştırmak güvenlidir).
-- =====================================================================

create table if not exists public.upload_checklists (
  id bigint generated always as identity primary key,
  article_id uuid not null references public.articles(id) on delete cascade,
  user_id uuid not null references public.profiles(id),
  status public.article_status not null,
  items text[] not null,
  created_at timestamptz not null default now()
);
alter table public.upload_checklists enable row level security;
drop policy if exists "upload checklists read" on public.upload_checklists;
create policy "upload checklists read" on public.upload_checklists for select to authenticated
  using (public.can_view_article(article_id));
revoke all on public.upload_checklists from anon;
revoke insert, update, delete on public.upload_checklists from authenticated;

create or replace function private.upload_checklist_keys()
returns text[] language sql immutable as $$
  select array['template','authors_clear','author_info','abstract_limit','refs_real','refs_cited',
               'items_cited','figures_not_ai','figure_dpi','title_ai','ref_count','abstract_numbers',
               'intro_paragraph']
$$;

drop function if exists public.author_submit(uuid, text);
create or replace function public.author_submit(p_article uuid, p_note text default null, p_checklist text[] default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Yalnızca yazarlar gönderebilir.'; end if;
  if not exists (select 1 from public.article_files where article_id = p_article and kind = 'manuscript') then
    raise exception 'Önce derlenmiş PDF yüklenmelidir.';
  end if;
  if p_checklist is null or not (private.upload_checklist_keys() <@ p_checklist) then
    raise exception 'Gönderimden önce kontrol listesindeki tüm maddeler işaretlenmelidir.';
  end if;
  insert into public.upload_checklists (article_id, user_id, status, items)
  values (p_article, auth.uid(), a.status, p_checklist);

  if a.status in ('draft', 'editor_revision') then
    update public.articles set status = 'editor1_review', updated_at = now() where id = p_article;
    perform private.log(p_article,
      case when a.status = 'draft' then 'Birincil Editöre gönderildi' else 'Revizyon sonrası Birincil Editöre gönderildi' end,
      p_note);
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' Birincil Editör onayınızı bekliyor.');

  elsif a.status = 'reviewer_revision' then
    update public.reviewer_assignments
       set decision = null, note = null, decided_at = null
     where article_id = p_article;
    update public.articles
       set status = 'under_review', round = round + 1, review_overdue_notified = false,
           review_deadline = now() + make_interval(days => review_days), updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Hakem revizyonu sonrası hakemlere yeniden gönderildi', p_note);
    perform private.notify(array(select reviewer_id from public.reviewer_assignments where article_id = p_article),
      p_article, private.title_of(p_article) || ' revize edildi, yeniden değerlendirmeniz bekleniyor.');

  elsif a.status = 'rework' then
    perform private.log(p_article, 'Yeni dergi için düzenleme tamamlandı', p_note);
    perform private.open_submit_window(p_article);

  elsif a.status = 'journal_revision' then
    update public.articles set status = 'journal_revision_done', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Dergi revizyonu tamamlandı', p_note);
    perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' için dergi revizyonu tamamlandı.');
  else
    raise exception 'Makale bu aşamada gönderilemez.';
  end if;
end $$;

revoke execute on function public.author_submit(uuid, text, text[]) from public, anon;
grant execute on function public.author_submit(uuid, text, text[]) to authenticated;

-- ---------------------------------------------------------------------
-- Hedef dergi bilgileri (yazar yüklerken girer)
-- ---------------------------------------------------------------------
alter table public.articles add column if not exists journal_publisher text;
alter table public.articles add column if not exists journal_quartile text;
alter table public.articles add column if not exists journal_indexes text;
alter table public.articles add column if not exists journal_url text;

create or replace function public.set_article_journal(
  p_article uuid, p_name text, p_publisher text, p_quartile text, p_indexes text, p_url text)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.is_editor()
          or (public.is_article_author(p_article) and a.status not in ('accepted', 'archived'))) then
    raise exception 'Dergi bilgilerini yalnızca yazarlar ve editörler değiştirebilir.';
  end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Dergi adı giriniz.'; end if;
  update public.articles
     set journal_name = trim(p_name),
         journal_publisher = nullif(trim(p_publisher), ''),
         journal_quartile = nullif(trim(p_quartile), ''),
         journal_indexes = nullif(trim(p_indexes), ''),
         journal_url = nullif(trim(p_url), ''),
         updated_at = now()
   where id = p_article;
end $$;

revoke execute on function public.set_article_journal(uuid, text, text, text, text, text) from public, anon;
grant execute on function public.set_article_journal(uuid, text, text, text, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- Yazar Bilgileri (merkezdeki kişiler). Herkes görür, yalnızca editörler değiştirir.
-- ---------------------------------------------------------------------
create table if not exists public.researchers (
  id uuid primary key default gen_random_uuid(),
  full_name text not null check (length(trim(full_name)) > 0),
  orcid text,
  email text,
  institution text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.researchers enable row level security;
drop policy if exists "researchers read" on public.researchers;
create policy "researchers read" on public.researchers for select to authenticated using (true);
drop policy if exists "researchers write" on public.researchers;
create policy "researchers write" on public.researchers for all to authenticated
  using (public.is_editor()) with check (public.is_editor());
revoke all on public.researchers from anon;
grant select, insert, update, delete on public.researchers to authenticated;

-- ---------------------------------------------------------------------
-- Makale Listesi (dergiye giden makaleler). Eski kayıtlar elle, sistemdekiler otomatik.
-- ---------------------------------------------------------------------
create table if not exists public.publications (
  id uuid primary key default gen_random_uuid(),
  article_id uuid unique references public.articles(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  sent_date date,
  journal text,
  author_name text,
  status text not null default 'Dergiye Gönderildi',
  note text,
  quartile text,
  indexes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.publications enable row level security;
drop policy if exists "publications read" on public.publications;
create policy "publications read" on public.publications for select to authenticated using (true);
drop policy if exists "publications write" on public.publications;
create policy "publications write" on public.publications for all to authenticated
  using (public.is_editor()) with check (public.is_editor());
revoke all on public.publications from anon;
grant select, insert, update, delete on public.publications to authenticated;

-- Makale durumuna göre listeyi güncelle
create or replace function private.sync_publication()
returns trigger language plpgsql security definer set search_path = public as $$
declare st text; nt text; first_author text;
begin
  if new.status = old.status then return new; end if;

  if new.status = 'submitted' and old.status = 'journal_revision_done' then
    st := 'Değerlendirmede'; nt := 'Revizyon dergiye gönderildi.';
  else
    st := case new.status
      when 'submitted' then 'Dergiye Gönderildi'
      when 'journal_revision' then 'Revizyon'
      when 'journal_rejected' then 'Red'
      when 'accepted' then 'Kabul'
      else null end;
    nt := case new.status
      when 'submitted' then 'Dergiye gönderildi.'
      when 'journal_revision' then 'Dergiden revizyon geldi.'
      when 'journal_rejected' then 'Dergi makaleyi reddetti.'
      when 'accepted' then 'Makale kabul edildi.'
      else null end;
  end if;
  if st is null then return new; end if;

  select name into first_author from public.article_authors where article_id = new.id order by position limit 1;

  insert into public.publications as p
    (article_id, title, sent_date, journal, author_name, status, note, quartile, indexes)
  values (new.id, new.title, current_date, new.journal_name, first_author, st, nt,
          new.journal_quartile, new.journal_indexes)
  on conflict (article_id) do update set
    title = excluded.title,
    -- yeni bir dergiye gönderildiyse tarih ve dergi bilgileri yenilenir
    sent_date = case when new.status = 'submitted' and p.journal is distinct from excluded.journal
                     then excluded.sent_date else p.sent_date end,
    journal = coalesce(excluded.journal, p.journal),
    quartile = coalesce(excluded.quartile, p.quartile),
    indexes = coalesce(excluded.indexes, p.indexes),
    author_name = coalesce(excluded.author_name, p.author_name),
    status = excluded.status,
    note = excluded.note,
    updated_at = now();
  return new;
end $$;

drop trigger if exists on_article_status_publication on public.articles;
create trigger on_article_status_publication
  after update of status on public.articles
  for each row execute function private.sync_publication();

revoke execute on function private.sync_publication() from public, anon, authenticated;
revoke execute on function private.upload_checklist_keys() from public, anon, authenticated;

-- Hâlihazırda dergi aşamasındaki makaleleri listeye ekle
insert into public.publications (article_id, title, sent_date, journal, author_name, status, note, quartile, indexes)
select a.id, a.title, a.updated_at::date, a.journal_name,
       (select name from public.article_authors where article_id = a.id order by position limit 1),
       case a.status when 'journal_revision' then 'Revizyon' when 'journal_rejected' then 'Red'
                     when 'accepted' then 'Kabul' else 'Dergiye Gönderildi' end,
       null, a.journal_quartile, a.journal_indexes
  from public.articles a
 where a.status in ('submitted', 'journal_revision', 'journal_revision_done', 'journal_rejected', 'accepted')
   and not exists (select 1 from public.publications p where p.article_id = a.id);

-- =====================================================================
-- 005: Dergi Revizyonu akışı (1. Editör → Yazar → 1. Editör Onayı → 24s Submit İzni)
-- =====================================================================
alter table public.article_files drop constraint if exists article_files_kind_check;
alter table public.article_files add constraint article_files_kind_check
  check (kind in ('manuscript', 'editor_note', 'reviewer_file', 'journal_file', 'journal_template', 'response'));

create or replace function public.add_file(p_article uuid, p_kind text, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare fid uuid; st public.article_status;
begin
  if split_part(p_path, '/', 1) <> p_article::text then raise exception 'Geçersiz dosya yolu.'; end if;
  select status into st from public.articles where id = p_article;
  if not found then raise exception 'Makale bulunamadı.'; end if;

  if p_kind in ('manuscript', 'response') and not public.is_article_author(p_article) then
    raise exception 'Bu dosyayı yalnızca yazarlar yükleyebilir.';
  elsif p_kind = 'manuscript' and not private.author_editable(st) then
    raise exception 'Makale PDF''i bu aşamada değiştirilemez.';
  elsif p_kind = 'journal_template' and not public.has_role('primary_editor') then
    raise exception 'Dergi şablonunu yalnızca Birincil Editör yükleyebilir.';
  elsif p_kind in ('editor_note', 'journal_file')
        and not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu dosyayı yalnızca editörler yükleyebilir.';
  elsif p_kind = 'reviewer_file' and not public.is_article_reviewer(p_article) then
    raise exception 'Bu dosyayı yalnızca atanmış hakemler yükleyebilir.';
  end if;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by)
  values (p_article, p_kind, p_path, p_name, auth.uid()) returning id into fid;
  return fid;
end $$;

drop function if exists public.journal_response(uuid, text, text, timestamptz);
create or replace function public.journal_response(
  p_article uuid,
  p_kind text,
  p_note text default null,
  p_deadline timestamptz default null,
  p_revision_type text default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  rev_label text;
  deadline_str text;
begin
  a := private.get_article(p_article);
  if a.status <> 'submitted' then raise exception 'Makale submitlenmiş durumda değil.'; end if;

  if p_kind = 'revision' then
    if not public.has_role('primary_editor') then
      raise exception 'Dergi revizyonunu yalnızca Birincil Editör başlatabilir.';
    end if;
    if p_deadline is not null and p_deadline < now() then
      raise exception 'Revizyon son tarihi geçmiş bir tarih olamaz.';
    end if;

    update public.articles
       set status = 'journal_revision',
           journal_deadline = p_deadline,
           updated_at = now()
     where id = p_article;

    rev_label := case nullif(trim(coalesce(p_revision_type, '')), '')
      when 'major' then 'Dergi revizyonu (Major)'
      when 'minor' then 'Dergi revizyonu (Minor)'
      else 'Dergi revizyonu'
    end;
    deadline_str := case when p_deadline is not null
      then ' — son tarih: ' || to_char(p_deadline at time zone 'Europe/Istanbul', 'DD.MM.YYYY HH24:MI')
      else ''
    end;

    perform private.log(p_article, rev_label || ' yazara iletildi (düzenlemeye açıldı' || deadline_str || ')', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için Birincil Editör dergi revizyonu başlattı. Makale düzenlemeye açıldı; dergi şablonu, dosyalar ve notları inceleyin.');

  elsif p_kind = 'rejected' then
    if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
      raise exception 'Bu işlemi editörler yapabilir.';
    end if;
    update public.articles set status = 'journal_rejected', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Dergiden red geldi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için dergiden red geldi.');
  else
    raise exception 'Geçersiz işlem.';
  end if;
end $$;

create or replace function public.author_submit(p_article uuid, p_note text default null, p_checklist text[] default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Yalnızca yazarlar gönderebilir.'; end if;
  if not exists (select 1 from public.article_files where article_id = p_article and kind = 'manuscript') then
    raise exception 'Önce derlenmiş PDF yüklenmelidir.';
  end if;
  if p_checklist is null or not (private.upload_checklist_keys() <@ p_checklist) then
    raise exception 'Gönderimden önce kontrol listesindeki tüm maddeler işaretlenmelidir.';
  end if;
  insert into public.upload_checklists (article_id, user_id, status, items)
  values (p_article, auth.uid(), a.status, p_checklist);

  if a.status in ('draft', 'editor_revision') then
    update public.articles set status = 'editor1_review', updated_at = now() where id = p_article;
    perform private.log(p_article,
      case when a.status = 'draft' then 'Birincil Editöre gönderildi' else 'Revizyon sonrası Birincil Editöre gönderildi' end,
      p_note);
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' Birincil Editör onayınızı bekliyor.');

  elsif a.status = 'reviewer_revision' then
    update public.reviewer_assignments
       set decision = null, note = null, decided_at = null
     where article_id = p_article;
    update public.articles
       set status = 'under_review', round = round + 1, review_overdue_notified = false,
           review_deadline = now() + make_interval(days => review_days), updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Hakem revizyonu sonrası hakemlere yeniden gönderildi', p_note);
    perform private.notify(array(select reviewer_id from public.reviewer_assignments where article_id = p_article),
      p_article, private.title_of(p_article) || ' revize edildi, yeniden değerlendirmeniz bekleniyor.');

  elsif a.status = 'rework' then
    perform private.log(p_article, 'Yeni dergi için düzenleme tamamlandı', p_note);
    perform private.open_submit_window(p_article);

  elsif a.status = 'journal_revision' then
    update public.articles
       set status = 'editor1_review',
           updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Dergi revizyonu tamamlandı — Birincil Editör onayına gönderildi', p_note);
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' için dergi revizyonu tamamlandı, Birincil Editör onayınızı bekliyor.');
  else
    raise exception 'Makale bu aşamada gönderilemez.';
  end if;
end $$;

create or replace function public.journal_revision_decide(
  p_article uuid,
  p_approve boolean,
  p_note text default null,
  p_deadline timestamptz default null
) returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then
    raise exception 'Dergi revizyonu onayını yalnızca Birincil Editör yapabilir.';
  end if;
  if a.status <> 'journal_revision_done' then
    raise exception 'Makale dergi revizyonu onayı aşamasında değil.';
  end if;

  if p_approve then
    perform private.log(p_article, 'Birincil Editör dergi revizyonunu onayladı', p_note);
    perform private.open_submit_window(p_article);
  else
    if coalesce(trim(p_note), '') = '' then
      raise exception 'Tekrar revizyon için not zorunludur.';
    end if;
    if p_deadline is not null and p_deadline < now() then
      raise exception 'Revizyon son tarihi geçmiş bir tarih olamaz.';
    end if;
    update public.articles
       set status = 'journal_revision',
           journal_deadline = coalesce(p_deadline, journal_deadline),
           updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Birincil Editör dergi revizyonunda ek düzeltme istedi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için Birincil Editör dergi revizyonunda ek düzeltme istedi. Makale yeniden düzenlemeye açıldı.');
  end if;
end $$;

create or replace function public.set_global_status(p_article uuid, p_status text, p_journal text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then
    raise exception 'Global durumu yalnızca Birincil Editör değiştirebilir.';
  end if;

  if p_status = 'submitted' then
    if a.status <> 'submit_declared' then
      raise exception 'Makale yazarın gönderim bildirimi yapılmadan Submitlenmiştir yapılamaz.';
    end if;
    update public.articles
       set status = 'submitted',
           journal_name = coalesce(nullif(trim(p_journal), ''), journal_name),
           journal_deadline = null,
           updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Durum: Submitlenmiştir');
    perform private.notify(private.author_ids(p_article) || private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' dergiye submitlenmiştir.');
  elsif p_status = 'accepted' then
    if a.status <> 'submitted' then raise exception 'Yalnızca submitlenmiş makale kabul edilebilir.'; end if;
    update public.articles set status = 'accepted', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Durum: Kabul Edilmiştir');
    perform private.notify(private.author_ids(p_article) || private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article, 'Tebrikler! ' || private.title_of(p_article) || ' dergi tarafından kabul edilmiştir.');
  else
    raise exception 'Geçersiz durum.';
  end if;
end $$;

create or replace function private.sync_publication()
returns trigger language plpgsql security definer set search_path = public as $$
declare st text; nt text; first_author text;
begin
  if new.status = old.status then return new; end if;

  if new.status = 'submitted' and exists (
    select 1 from public.publications p
     where p.article_id = new.id
       and p.status = 'Revizyon'
       and p.journal is not distinct from new.journal_name
  ) then
    st := 'Değerlendirmede'; nt := 'Revizyon dergiye gönderildi.';
  else
    st := case new.status
      when 'submitted' then 'Dergiye Gönderildi'
      when 'journal_revision' then 'Revizyon'
      when 'journal_rejected' then 'Red'
      when 'accepted' then 'Kabul'
      else null end;
    nt := case new.status
      when 'submitted' then 'Dergiye gönderildi.'
      when 'journal_revision' then 'Dergiden revizyon geldi.'
      when 'journal_rejected' then 'Dergi makaleyi reddetti.'
      when 'accepted' then 'Makale kabul edildi.'
      else null end;
  end if;
  if st is null then return new; end if;

  select name into first_author from public.article_authors where article_id = new.id order by position limit 1;

  insert into public.publications as p
    (article_id, title, sent_date, journal, author_name, status, note, quartile, indexes)
  values (new.id, new.title, current_date, new.journal_name, first_author, st, nt,
          new.journal_quartile, new.journal_indexes)
  on conflict (article_id) do update set
    title = excluded.title,
    sent_date = case when new.status = 'submitted' and p.journal is distinct from excluded.journal
                     then excluded.sent_date else p.sent_date end,
    journal = coalesce(excluded.journal, p.journal),
    quartile = coalesce(excluded.quartile, p.quartile),
    indexes = coalesce(excluded.indexes, p.indexes),
    author_name = coalesce(excluded.author_name, p.author_name),
    status = excluded.status,
    note = excluded.note,
    updated_at = now();
  return new;
end $$;

revoke execute on function
  public.journal_response(uuid, text, text, timestamptz, text),
  public.journal_revision_decide(uuid, boolean, text, timestamptz),
  public.add_file(uuid, text, text, text),
  public.author_submit(uuid, text, text[]),
  public.set_global_status(uuid, text, text)
from public, anon;

grant execute on function
  public.journal_response(uuid, text, text, timestamptz, text),
  public.journal_revision_decide(uuid, boolean, text, timestamptz),
  public.add_file(uuid, text, text, text),
  public.author_submit(uuid, text, text[]),
  public.set_global_status(uuid, text, text)
to authenticated;

revoke execute on function private.sync_publication() from public, anon, authenticated;

-- =====================================================================
-- 006: Makale Listesi'ndeki (sonradan eklenen) makaleleri 1. Editörün
--      sorumlu yazara dergi revizyonu için düzenlemeye açabilmesi.
-- =====================================================================
create or replace function public.open_publication_revision(
  p_publication uuid,
  p_author_id uuid,
  p_note text default null,
  p_deadline timestamptz default null,
  p_revision_type text default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  pub public.publications;
  prof public.profiles;
  art public.articles;
  aid uuid;
  rev_label text;
  deadline_str text;
begin
  if not public.has_role('primary_editor') then
    raise exception 'Makale listesinden dergi revizyonunu yalnızca Birincil Editör açabilir.';
  end if;

  select * into pub from public.publications where id = p_publication for update;
  if not found then
    raise exception 'Makale listesi kaydı bulunamadı.';
  end if;

  if p_deadline is not null and p_deadline < now() then
    raise exception 'Revizyon son tarihi geçmiş bir tarih olamaz.';
  end if;

  if pub.article_id is not null then
    select * into art from public.articles where id = pub.article_id for update;
    if found then
      if art.status = 'submitted' then
        perform public.journal_response(art.id, 'revision', p_note, p_deadline, p_revision_type);
        return art.id;
      elsif art.status = 'journal_revision' then
        raise exception 'Bu makale zaten dergi revizyonu aşamasında.';
      else
        raise exception 'Bu makale mevcut durumunda (''%'') dergi revizyonuna açılamaz.', art.status;
      end if;
    end if;
  end if;

  if p_author_id is null then
    raise exception 'Lütfen sistemde kayıtlı sorumlu yazarı seçin.';
  end if;
  select * into prof from public.profiles where id = p_author_id;
  if not found then
    raise exception 'Seçilen sorumlu yazar sistemde bulunamadı.';
  end if;

  insert into public.articles (
    title,
    abstract,
    owner_id,
    status,
    journal_name,
    journal_quartile,
    journal_indexes,
    journal_deadline
  ) values (
    pub.title,
    coalesce(nullif(trim(pub.note), ''), 'Makale listesinden dergi revizyonu için aktarıldı.'),
    p_author_id,
    'journal_revision',
    nullif(trim(coalesce(pub.journal, '')), ''),
    nullif(trim(coalesce(pub.quartile, '')), ''),
    nullif(trim(coalesce(pub.indexes, '')), ''),
    p_deadline
  ) returning id into aid;

  insert into public.article_authors (article_id, position, user_id, name)
  values (
    aid,
    1,
    p_author_id,
    coalesce(nullif(trim(prof.full_name), ''), nullif(trim(coalesce(pub.author_name, '')), ''), prof.email)
  );

  update public.publications
     set article_id = aid,
         status = 'Revizyon',
         note = coalesce(nullif(trim(coalesce(p_note, '')), ''), 'Dergiden revizyon geldi.'),
         updated_at = now()
   where id = p_publication;

  rev_label := case nullif(trim(coalesce(p_revision_type, '')), '')
    when 'major' then 'Dergi revizyonu (Major)'
    when 'minor' then 'Dergi revizyonu (Minor)'
    else 'Dergi revizyonu'
  end;
  deadline_str := case when p_deadline is not null
    then ' — son tarih: ' || to_char(p_deadline at time zone 'Europe/Istanbul', 'DD.MM.YYYY HH24:MI')
    else ''
  end;

  perform private.log(aid, rev_label || ' — Makale Listesinden yazara düzenlemeye açıldı' || deadline_str, p_note);
  perform private.notify(
    array[p_author_id],
    aid,
    '"' || pub.title || '" için Birincil Editör Makale Listesinden dergi revizyonu başlattı. Makale düzenlemeye açıldı; dergi şablonu, dosyalar ve notları inceleyin.'
  );

  return aid;
end $$;

revoke execute on function public.open_publication_revision(uuid, uuid, text, timestamptz, text) from public, anon;
grant execute on function public.open_publication_revision(uuid, uuid, text, timestamptz, text) to authenticated;

-- =====================================================================
-- 008: Güvenlik Sertleştirmesi (OWASP / ISO 27001) + ISO 9001:2015 Uyumluluk
--   1) Stored XSS koruması: set_article_journal yalnızca http(s) URL kabul eder
--   2) Storage MIME whitelist + add_file path/uzantı/PDF sıkılaştırması
--   3) Kör hakemlik RLS sıkılaştırması + anonimleştirilmiş get_article_reviews RPC
--   4) Girdi sınırları (extend_review, assign_reviewers, title/abstract uzunluk)
--   5) ISO 9001 doküman takip kodu (NRN-YYYY-0001) ve dosya sürüm no (v1, v2...)
--   6) ISO 9001 değiştirilemez denetim izi (audit_logs) + gerekçeli silme kaydı
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ISO 9001 Doküman Takip Kodu (articles.doc_code: NRN-YYYY-0001)
-- ---------------------------------------------------------------------
create sequence if not exists public.article_doc_seq;

alter table public.articles add column if not exists doc_code text;

create or replace function private.assign_article_doc_code() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.doc_code is null or trim(new.doc_code) = '' then
    new.doc_code := 'NRN-' || to_char(coalesce(new.created_at, now()) at time zone 'Europe/Istanbul', 'YYYY')
                    || '-' || lpad(nextval('public.article_doc_seq')::text, 4, '0');
  end if;
  return new;
end $$;

drop trigger if exists trg_article_doc_code on public.articles;
create trigger trg_article_doc_code
  before insert on public.articles
  for each row execute function private.assign_article_doc_code();

-- Mevcut makalelere kronolojik sırayla doküman kodu ata
do $$
declare r record;
begin
  for r in select id, created_at from public.articles where doc_code is null order by created_at, id loop
    update public.articles
       set doc_code = 'NRN-' || to_char(r.created_at at time zone 'Europe/Istanbul', 'YYYY')
                      || '-' || lpad(nextval('public.article_doc_seq')::text, 4, '0')
     where id = r.id;
  end loop;
end $$;

create unique index if not exists articles_doc_code_uidx on public.articles (doc_code);

-- ---------------------------------------------------------------------
-- 2) ISO 9001 Dosya Sürüm Numaralandırma (article_files.version)
-- ---------------------------------------------------------------------
alter table public.article_files add column if not exists version int not null default 1;

with ranked as (
  select id, row_number() over (partition by article_id, kind order by created_at, id) as rn
    from public.article_files
)
update public.article_files f
   set version = ranked.rn
  from ranked
 where f.id = ranked.id
   and f.version is distinct from ranked.rn;

-- ---------------------------------------------------------------------
-- 3) ISO 9001 Değiştirilemez Denetim İzi (audit_logs — append-only)
-- ---------------------------------------------------------------------
create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references public.profiles(id) on delete set null,
  actor_email text,
  entity_type text not null,
  entity_id text,
  action text not null,
  summary text not null,
  details jsonb,
  created_at timestamptz not null default now()
);

create index if not exists audit_logs_created_idx on public.audit_logs (created_at desc);
create index if not exists audit_logs_entity_idx on public.audit_logs (entity_type, created_at desc);

alter table public.audit_logs enable row level security;
drop policy if exists "audit logs read" on public.audit_logs;
create policy "audit logs read" on public.audit_logs for select to authenticated
  using (public.has_role('admin') or public.has_role('primary_editor'));

revoke all on public.audit_logs from anon;
revoke insert, update, delete, truncate on public.audit_logs from authenticated;
grant select on public.audit_logs to authenticated;

create or replace function private.audit(
  p_entity_type text,
  p_entity_id text,
  p_action text,
  p_summary text,
  p_details jsonb default null
) returns void language plpgsql security definer set search_path = public as $$
declare em text;
begin
  if auth.uid() is not null then
    select email into em from public.profiles where id = auth.uid();
  end if;
  insert into public.audit_logs (actor_id, actor_email, entity_type, entity_id, action, summary, details)
  values (auth.uid(), em, p_entity_type, p_entity_id, p_action, p_summary, p_details);
end $$;

-- Rol değişiklikleri denetim tetikleyicisi
create or replace function private.audit_user_roles() returns trigger
language plpgsql security definer set search_path = public as $$
declare target_email text;
begin
  if tg_op = 'INSERT' then
    select email into target_email from public.profiles where id = new.user_id;
    perform private.audit('user_role', new.user_id::text, 'GRANT',
      coalesce(target_email, new.user_id::text) || ' kullanıcısına "' || new.role::text || '" rolü verildi',
      jsonb_build_object('user_id', new.user_id, 'email', target_email, 'role', new.role));
    return new;
  elsif tg_op = 'DELETE' then
    select email into target_email from public.profiles where id = old.user_id;
    perform private.audit('user_role', old.user_id::text, 'REVOKE',
      coalesce(target_email, old.user_id::text) || ' kullanıcısından "' || old.role::text || '" rolü kaldırıldı',
      jsonb_build_object('user_id', old.user_id, 'email', target_email, 'role', old.role));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_user_roles on public.user_roles;
create trigger trg_audit_user_roles
  after insert or delete on public.user_roles
  for each row execute function private.audit_user_roles();

-- Kayıt bekleyen rol davetleri denetim tetikleyicisi
create or replace function private.audit_role_invites() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('role_invite', new.email, 'INSERT',
      new.email || ' için "' || new.role::text || '" rol daveti eklendi',
      jsonb_build_object('email', new.email, 'role', new.role));
    return new;
  elsif tg_op = 'DELETE' then
    perform private.audit('role_invite', old.email, 'DELETE',
      old.email || ' için "' || old.role::text || '" rol daveti silindi',
      jsonb_build_object('email', old.email, 'role', old.role));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_role_invites on public.role_invites;
create trigger trg_audit_role_invites
  after insert or delete on public.role_invites
  for each row execute function private.audit_role_invites();

-- Makale Listesi değişiklikleri denetim tetikleyicisi
create or replace function private.audit_publications() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('publication', new.id::text, 'INSERT',
      'Makale Listesi kaydı eklendi: ' || new.title,
      jsonb_build_object('title', new.title, 'journal', new.journal, 'status', new.status, 'author', new.author_name));
    return new;
  elsif tg_op = 'UPDATE' then
    perform private.audit('publication', new.id::text, 'UPDATE',
      'Makale Listesi kaydı güncellendi: ' || new.title || ' (' || old.status || ' → ' || new.status || ')',
      jsonb_build_object('title', new.title, 'old_status', old.status, 'new_status', new.status, 'journal', new.journal));
    return new;
  elsif tg_op = 'DELETE' then
    perform private.audit('publication', old.id::text, 'DELETE',
      'Makale Listesi kaydı silindi: ' || old.title,
      jsonb_build_object('title', old.title, 'journal', old.journal, 'status', old.status));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_publications on public.publications;
create trigger trg_audit_publications
  after insert or update or delete on public.publications
  for each row execute function private.audit_publications();

-- Yazar Bilgileri değişiklikleri denetim tetikleyicisi
create or replace function private.audit_researchers() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('researcher', new.id::text, 'INSERT',
      'Yazar Bilgisi eklendi: ' || new.full_name,
      jsonb_build_object('full_name', new.full_name, 'orcid', new.orcid, 'email', new.email));
    return new;
  elsif tg_op = 'UPDATE' then
    perform private.audit('researcher', new.id::text, 'UPDATE',
      'Yazar Bilgisi güncellendi: ' || new.full_name,
      jsonb_build_object('full_name', new.full_name, 'orcid', new.orcid, 'email', new.email));
    return new;
  elsif tg_op = 'DELETE' then
    perform private.audit('researcher', old.id::text, 'DELETE',
      'Yazar Bilgisi silindi: ' || old.full_name,
      jsonb_build_object('full_name', old.full_name, 'orcid', old.orcid, 'email', old.email));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_researchers on public.researchers;
create trigger trg_audit_researchers
  after insert or update or delete on public.researchers
  for each row execute function private.audit_researchers();

-- ---------------------------------------------------------------------
-- 4) Gerekçeli ve denetim izli makale silme (ISO 9001 Madde 7.5.3)
-- ---------------------------------------------------------------------
drop function if exists public.delete_article(uuid);
create or replace function public.delete_article(p_article uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  authors uuid[];
  author_names text[];
  ev_count int;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then
    raise exception 'Makaleyi yalnızca Birincil Editör silebilir.';
  end if;
  if coalesce(trim(p_reason), '') = '' then
    raise exception 'ISO 9001 kayıt izlenebilirliği için silme gerekçesi zorunludur.';
  end if;

  authors := private.author_ids(p_article);
  select array_agg(name order by position) into author_names from public.article_authors where article_id = p_article;
  select count(*) into ev_count from public.article_events where article_id = p_article;

  perform private.audit(
    'article',
    p_article::text,
    'ARTICLE_DELETE',
    '[' || coalesce(a.doc_code, p_article::text) || '] "' || a.title || '" makalesi silindi. Gerekçe: ' || trim(p_reason),
    jsonb_build_object(
      'doc_code', a.doc_code,
      'title', a.title,
      'status', a.status,
      'journal_name', a.journal_name,
      'authors', author_names,
      'events_count', ev_count,
      'reason', trim(p_reason)
    )
  );

  delete from public.articles where id = p_article;
  perform private.notify(authors, null, '"' || a.title || '" başlıklı makale Birincil Editör tarafından silindi. Gerekçe: ' || trim(p_reason));
end $$;

-- ---------------------------------------------------------------------
-- 5) Stored XSS Koruması (set_article_journal URL şema kontrolü)
-- ---------------------------------------------------------------------
create or replace function public.set_article_journal(
  p_article uuid, p_name text, p_publisher text, p_quartile text, p_indexes text, p_url text)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  clean_url text;
begin
  a := private.get_article(p_article);
  if not (public.is_editor()
          or (public.is_article_author(p_article) and a.status not in ('accepted', 'archived'))) then
    raise exception 'Dergi bilgilerini yalnızca yazarlar ve editörler değiştirebilir.';
  end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Dergi adı giriniz.'; end if;

  clean_url := nullif(trim(coalesce(p_url, '')), '');
  if clean_url is not null and clean_url !~* '^https?://' then
    raise exception 'Dergi linki yalnızca http:// veya https:// ile başlayabilir.';
  end if;

  update public.articles
     set journal_name = trim(p_name),
         journal_publisher = nullif(trim(p_publisher), ''),
         journal_quartile = nullif(trim(p_quartile), ''),
         journal_indexes = nullif(trim(p_indexes), ''),
         journal_url = clean_url,
         updated_at = now()
   where id = p_article;
end $$;

-- ---------------------------------------------------------------------
-- 6) Storage MIME Whitelist + add_file Path/Uzantı/Sürüm Sıkılaştırması
-- ---------------------------------------------------------------------
update storage.buckets
   set allowed_mime_types = array[
     'application/pdf',
     'application/msword',
     'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
     'application/vnd.ms-excel',
     'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
     'application/vnd.ms-powerpoint',
     'application/vnd.openxmlformats-officedocument.presentationml.presentation',
     'application/zip',
     'application/x-zip-compressed',
     'application/x-rar-compressed',
     'application/gzip',
     'application/x-tex',
     'text/plain',
     'text/csv',
     'text/markdown',
     'image/png',
     'image/jpeg',
     'image/webp',
     'image/tiff',
     'application/octet-stream'
   ]
 where id = 'articles';

create or replace function public.add_file(p_article uuid, p_kind text, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  fid uuid;
  st public.article_status;
  next_ver int;
begin
  if p_path is null or p_path !~ '^[0-9a-f-]{36}/[a-z0-9_.-]+$' or p_path like '%..%' then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if split_part(p_path, '/', 1) <> p_article::text then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if coalesce(trim(p_name), '') = '' or length(p_name) > 255 then
    raise exception 'Geçersiz dosya adı.';
  end if;
  if lower(p_name) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$'
     or lower(p_path) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$' then
    raise exception 'Bu dosya türü güvenlik nedeniyle yüklenemez.';
  end if;
  if p_kind = 'manuscript' and (lower(p_name) !~ '\.pdf$' or lower(p_path) !~ '\.pdf$') then
    raise exception 'Makale dosyası PDF (.pdf) olmalıdır.';
  end if;

  select status into st from public.articles where id = p_article;
  if not found then raise exception 'Makale bulunamadı.'; end if;

  if p_kind in ('manuscript', 'response') and not public.is_article_author(p_article) then
    raise exception 'Bu dosyayı yalnızca yazarlar yükleyebilir.';
  elsif p_kind = 'manuscript' and not private.author_editable(st) then
    raise exception 'Makale PDF''i bu aşamada değiştirilemez.';
  elsif p_kind = 'journal_template' and not public.has_role('primary_editor') then
    raise exception 'Dergi şablonunu yalnızca Birincil Editör yükleyebilir.';
  elsif p_kind in ('editor_note', 'journal_file')
        and not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu dosyayı yalnızca editörler yükleyebilir.';
  elsif p_kind = 'reviewer_file' and not public.is_article_reviewer(p_article) then
    raise exception 'Bu dosyayı yalnızca atanmış hakemler yükleyebilir.';
  end if;

  select coalesce(max(version), 0) + 1 into next_ver
    from public.article_files
   where article_id = p_article and kind = p_kind;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by, version)
  values (p_article, p_kind, p_path, trim(p_name), auth.uid(), next_ver)
  returning id into fid;
  return fid;
end $$;

-- ---------------------------------------------------------------------
-- 7) Kör Hakemlik (Blind Review) RLS & Anonim RPC Sıkılaştırması
-- ---------------------------------------------------------------------
-- Hakemler diğer hakemlerin dosyalarını REST API veya Storage üzerinden okuyamaz
drop policy if exists "files read" on public.article_files;
create policy "files read" on public.article_files for select to authenticated
  using (
    public.can_view_article(article_id)
    and not (
      kind = 'reviewer_file'
      and uploaded_by <> auth.uid()
      and not public.is_editor()
      and not public.is_article_author(article_id)
    )
  );

drop policy if exists "article files read" on storage.objects;
create policy "article files read" on storage.objects for select to authenticated
  using (
    bucket_id = 'articles'
    and public.can_view_article(((storage.foldername(name))[1])::uuid)
    and not (
      name like '%/reviewer_file-%'
      and not public.is_editor()
      and not public.is_article_author(((storage.foldername(name))[1])::uuid)
      and not exists (
        select 1 from public.article_files af
         where af.path = name and af.uploaded_by = auth.uid()
      )
    )
  );

-- reviewer_assignments: yazarlar doğrudan reviewer_id UUID'lerini okuyamasın
drop policy if exists "assignments read" on public.reviewer_assignments;
create policy "assignments read" on public.reviewer_assignments for select to authenticated
  using (reviewer_id = auth.uid() or public.is_editor());

-- Makale hakem değerlendirmelerini rolüne göre (yazara anonim, editöre isimli) döndüren RPC
create or replace function public.get_article_reviews(p_article uuid)
returns table (
  reviewer_id uuid,
  reviewer_label text,
  decision text,
  note text,
  decided_at timestamptz
) language plpgsql stable security definer set search_path = public as $$
begin
  if not public.can_view_article(p_article) then
    raise exception 'Bu makaleyi görüntüleme yetkiniz yok.';
  end if;

  if public.is_editor() then
    return query
    select ra.reviewer_id,
           coalesce(nullif(trim(p.full_name), ''), p.email) as reviewer_label,
           ra.decision,
           ra.note,
           ra.decided_at
      from public.reviewer_assignments ra
      join public.profiles p on p.id = ra.reviewer_id
     where ra.article_id = p_article
     order by ra.assigned_at, ra.reviewer_id;
  elsif public.is_article_author(p_article) then
    return query
    select null::uuid as reviewer_id,
           'Hakem ' || row_number() over (order by ra.assigned_at, ra.reviewer_id) as reviewer_label,
           ra.decision,
           ra.note,
           ra.decided_at
      from public.reviewer_assignments ra
     where ra.article_id = p_article
     order by ra.assigned_at, ra.reviewer_id;
  else
    -- Hakem yalnızca kendi atamasını görür
    return query
    select ra.reviewer_id,
           'Değerlendirmeniz'::text as reviewer_label,
           ra.decision,
           ra.note,
           ra.decided_at
      from public.reviewer_assignments ra
     where ra.article_id = p_article and ra.reviewer_id = auth.uid();
  end if;
end $$;

-- Hakem karar logu yazarlara actor_id sızdırmasın (actor_id = null)
create or replace function public.reviewer_decide(p_article uuid, p_decision text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.is_article_reviewer(p_article) then raise exception 'Bu makalenin hakemi değilsiniz.'; end if;
  if a.status <> 'under_review' then raise exception 'Makale değerlendirme aşamasında değil.'; end if;
  if p_decision not in ('approve', 'revision') then raise exception 'Geçersiz karar.'; end if;
  if p_decision = 'revision' and coalesce(trim(p_note), '') = '' then raise exception 'Revizyon notu zorunludur.'; end if;
  if a.review_deadline < now() then raise exception 'Değerlendirme süresi doldu.'; end if;

  update public.reviewer_assignments
     set decision = p_decision, note = nullif(trim(coalesce(p_note, '')), ''), decided_at = now()
   where article_id = p_article and reviewer_id = auth.uid() and decision is null;
  if not found then raise exception 'Bu tur için kararınızı zaten verdiniz.'; end if;

  insert into public.article_events (article_id, actor_id, action)
  values (p_article, null, case when p_decision = 'approve' then 'Bir hakem onayladı' else 'Bir hakem revizyon istedi' end);

  perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
    p_article, private.title_of(p_article) || ': bir hakem değerlendirmesini tamamladı.');
  perform private.evaluate_review(p_article);
end $$;

-- ---------------------------------------------------------------------
-- 8) Girdi Sınırları (extend_review, assign_reviewers, create/update_article)
-- ---------------------------------------------------------------------
create or replace function public.extend_review(p_article uuid, p_days int)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Yalnızca editörler süre uzatabilir.';
  end if;
  if a.status <> 'under_review' then raise exception 'Makale hakem değerlendirmesinde değil.'; end if;
  if p_days is null or p_days < 1 or p_days > 90 then
    raise exception 'Uzatma süresi 1 ile 90 gün arasında olmalıdır.';
  end if;
  update public.articles
     set review_deadline = greatest(review_deadline, now()) + make_interval(days => p_days),
         review_overdue_notified = false, updated_at = now()
   where id = p_article;
  perform private.log(p_article, 'Hakem süresi ' || p_days || ' gün uzatıldı');
  perform private.notify(array(select reviewer_id from public.reviewer_assignments
                               where article_id = p_article and decision is null),
    p_article, private.title_of(p_article) || ' için değerlendirme süreniz ' || p_days || ' gün uzatıldı.');
end $$;

create or replace function public.assign_reviewers(p_article uuid, p_reviewers uuid[], p_days int)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; r uuid;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Hakem atamasını editörler yapar.';
  end if;
  if a.status <> 'reviewer_assignment' then raise exception 'Makale hakem ataması aşamasında değil.'; end if;
  if (select count(distinct x) from unnest(p_reviewers) x) <> 3 then raise exception 'Tam olarak 3 farklı hakem seçilmelidir.'; end if;
  if p_days is null or p_days < 1 or p_days > 90 then raise exception 'Değerlendirme süresi 1 ile 90 gün arasında olmalıdır.'; end if;

  foreach r in array p_reviewers loop
    if not exists (select 1 from public.user_roles where user_id = r and role = 'reviewer') then
      raise exception 'Seçilen kişilerden biri Hakem rolüne sahip değil.';
    end if;
    if r = any(private.author_ids(p_article)) then
      raise exception 'Makalenin yazarı hakem olarak atanamaz.';
    end if;
  end loop;

  delete from public.reviewer_assignments where article_id = p_article;
  insert into public.reviewer_assignments (article_id, reviewer_id)
  select p_article, x from unnest(p_reviewers) x;

  update public.articles
     set status = 'under_review', review_days = p_days, review_overdue_notified = false,
         review_deadline = now() + make_interval(days => p_days), updated_at = now()
   where id = p_article;
  perform private.log(p_article, '3 hakem atandı (' || p_days || ' gün süre)');
  perform private.notify(p_reviewers, p_article,
    private.title_of(p_article) || ' size hakem olarak atandı. Süre: ' || p_days || ' gün.');
end $$;

create or replace function public.create_article(p_title text, p_abstract text, p_authors jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare aid uuid; au jsonb;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısınız.'; end if;
  if coalesce(trim(p_title), '') = '' or coalesce(trim(p_abstract), '') = '' then
    raise exception 'Başlık ve abstract zorunludur.';
  end if;
  if length(trim(p_title)) > 500 or length(trim(p_abstract)) > 15000 then
    raise exception 'Başlık en fazla 500, abstract en fazla 15000 karakter olabilir.';
  end if;
  if jsonb_array_length(coalesce(p_authors, '[]')) = 0 then
    raise exception 'En az 1. yazar girilmelidir.';
  end if;

  insert into public.articles (title, abstract, owner_id)
  values (trim(p_title), trim(p_abstract), auth.uid()) returning id into aid;

  for au in select * from jsonb_array_elements(p_authors) loop
    insert into public.article_authors (article_id, position, user_id, name)
    values (aid, (au->>'position')::int, nullif(au->>'user_id', '')::uuid, au->>'name');
  end loop;

  if not exists (select 1 from public.article_authors where article_id = aid and position = 1) then
    raise exception '1. yazar zorunludur.';
  end if;

  perform private.log(aid, 'Makale oluşturuldu');
  return aid;
end $$;

create or replace function public.update_article(p_article uuid, p_title text, p_abstract text, p_authors jsonb, p_pdf_changed boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; au jsonb;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Makaleyi yalnızca yazarları düzenleyebilir.'; end if;
  if not private.author_editable(a.status) then
    raise exception 'Makale bu aşamada düzenlenemez. Değişiklik için revizyon beklenmelidir.';
  end if;
  if coalesce(trim(p_title), '') = '' or coalesce(trim(p_abstract), '') = '' then
    raise exception 'Başlık ve abstract zorunludur.';
  end if;
  if length(trim(p_title)) > 500 or length(trim(p_abstract)) > 15000 then
    raise exception 'Başlık en fazla 500, abstract en fazla 15000 karakter olabilir.';
  end if;
  if jsonb_array_length(coalesce(p_authors, '[]')) = 0 then raise exception 'En az bir yazar girilmelidir.'; end if;

  update public.articles set title = trim(p_title), abstract = trim(p_abstract), updated_at = now() where id = p_article;
  delete from public.article_authors where article_id = p_article;
  for au in select * from jsonb_array_elements(p_authors) loop
    insert into public.article_authors (article_id, position, user_id, name)
    values (p_article, (au->>'position')::int, nullif(au->>'user_id', '')::uuid, au->>'name');
  end loop;
  if not exists (select 1 from public.article_authors where article_id = p_article and position = 1) then
    raise exception '1. yazar zorunludur.';
  end if;

  perform private.log(p_article, case when p_pdf_changed then 'Yazar makaleyi düzenledi (PDF güncellendi)' else 'Yazar makale bilgilerini düzenledi' end);
  if a.status = 'editor1_review' then
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' yazar tarafından düzenlendi.');
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Yetkiler
-- ---------------------------------------------------------------------
revoke execute on function
  public.delete_article(uuid, text),
  public.get_article_reviews(uuid),
  public.set_article_journal(uuid, text, text, text, text, text),
  public.add_file(uuid, text, text, text),
  public.reviewer_decide(uuid, text, text),
  public.extend_review(uuid, int),
  public.assign_reviewers(uuid, uuid[], int),
  public.create_article(text, text, jsonb),
  public.update_article(uuid, text, text, jsonb, boolean)
from public, anon;

grant execute on function
  public.delete_article(uuid, text),
  public.get_article_reviews(uuid),
  public.set_article_journal(uuid, text, text, text, text, text),
  public.add_file(uuid, text, text, text),
  public.reviewer_decide(uuid, text, text),
  public.extend_review(uuid, int),
  public.assign_reviewers(uuid, uuid[], int),
  public.create_article(text, text, jsonb),
  public.update_article(uuid, text, text, jsonb, boolean)
to authenticated;

revoke execute on function
  private.assign_article_doc_code(),
  private.audit(text, text, text, text, jsonb),
  private.audit_user_roles(),
  private.audit_role_invites(),
  private.audit_publications(),
  private.audit_researchers()
from public, anon, authenticated;


-- =====================================================================
-- 009: Yazar dosya yönetimi (yüklenen dosyaları geri çekme ve değiştirme)
--   - Yalnızca makalenin yazarı, yalnızca yazar dosyalarını ('manuscript', 'response')
--     ve yalnızca düzenlemeye açık aşamalarda geri çekebilir / değiştirebilir.
--   - Tüm işlemler süreç geçmişine (article_events) ve ISO 9001 denetim izine
--     (audit_logs) kaydedilir.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

-- 1) Yazar: yüklediği dosyayı geri çek
create or replace function public.delete_author_file(p_file_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  f public.article_files;
  a public.articles;
  manuscript_count int;
begin
  select * into f from public.article_files where id = p_file_id for update;
  if not found then raise exception 'Dosya bulunamadı.'; end if;

  a := private.get_article(f.article_id);
  if not public.is_article_author(f.article_id) then
    raise exception 'Yalnızca makalenin yazarları dosya geri çekebilir.';
  end if;
  if f.kind not in ('manuscript', 'response') then
    raise exception 'Yalnızca yazar tarafından yüklenen dosyalar geri çekilebilir.';
  end if;
  if not private.author_editable(a.status) then
    raise exception 'Makale bu aşamadayken dosya geri çekilemez.';
  end if;

  if f.kind = 'manuscript' and a.status = 'editor1_review' then
    select count(*) into manuscript_count
      from public.article_files
     where article_id = f.article_id and kind = 'manuscript';
    if manuscript_count <= 1 then
      raise exception 'Birincil Editör onayındayken tek makale PDF''i geri çekilemez; "Değiştir" ile yenisini yükleyebilirsiniz.';
    end if;
  end if;

  delete from public.article_files where id = p_file_id;

  perform private.log(f.article_id, 'Yazar dosyayı geri çekti: ' || f.file_name);
  perform private.audit(
    'article_file',
    f.id::text,
    'DELETE',
    '[' || coalesce(a.doc_code, a.id::text) || '] Yazar dosyayı geri çekti: ' || f.file_name,
    jsonb_build_object('article_id', f.article_id, 'kind', f.kind, 'file_name', f.file_name, 'version', f.version)
  );

  if a.status = 'editor1_review' then
    perform private.notify(
      private.role_ids(array['primary_editor']::public.app_role[]),
      f.article_id,
      private.title_of(f.article_id) || ' için yazar bir dosyayı geri çekti: ' || f.file_name
    );
  end if;

  return f.path;
end $$;

-- 2) Yazar: yüklediği dosyayı yenisiyle atomik olarak değiştir
create or replace function public.replace_author_file(
  p_old_file_id uuid,
  p_new_path text,
  p_new_name text
) returns text language plpgsql security definer set search_path = public as $$
declare
  old_f public.article_files;
  a public.articles;
  next_ver int;
begin
  select * into old_f from public.article_files where id = p_old_file_id for update;
  if not found then raise exception 'Değiştirilecek dosya bulunamadı.'; end if;

  a := private.get_article(old_f.article_id);
  if not public.is_article_author(old_f.article_id) then
    raise exception 'Yalnızca makalenin yazarları dosya değiştirebilir.';
  end if;
  if old_f.kind not in ('manuscript', 'response') then
    raise exception 'Yalnızca yazar tarafından yüklenen dosyalar değiştirilebilir.';
  end if;
  if not private.author_editable(a.status) then
    raise exception 'Makale bu aşamadayken dosya değiştirilemez.';
  end if;

  if p_new_path is null or p_new_path !~ '^[0-9a-f-]{36}/[a-z0-9_.-]+$' or p_new_path like '%..%' then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if split_part(p_new_path, '/', 1) <> old_f.article_id::text then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if coalesce(trim(p_new_name), '') = '' or length(p_new_name) > 255 then
    raise exception 'Geçersiz dosya adı.';
  end if;
  if lower(p_new_name) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$'
     or lower(p_new_path) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$' then
    raise exception 'Bu dosya türü güvenlik nedeniyle yüklenemez.';
  end if;
  if old_f.kind = 'manuscript' and (lower(p_new_name) !~ '\.pdf$' or lower(p_new_path) !~ '\.pdf$') then
    raise exception 'Makale dosyası PDF (.pdf) olmalıdır.';
  end if;

  select coalesce(max(version), 0) + 1 into next_ver
    from public.article_files
   where article_id = old_f.article_id and kind = old_f.kind;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by, version)
  values (old_f.article_id, old_f.kind, p_new_path, trim(p_new_name), auth.uid(), next_ver);

  delete from public.article_files where id = p_old_file_id;

  perform private.log(old_f.article_id, 'Yazar dosyayı değiştirdi: ' || old_f.file_name || ' → ' || trim(p_new_name));
  perform private.audit(
    'article_file',
    old_f.id::text,
    'REPLACE',
    '[' || coalesce(a.doc_code, a.id::text) || '] Yazar dosyayı değiştirdi: ' || old_f.file_name || ' → ' || trim(p_new_name),
    jsonb_build_object(
      'article_id', old_f.article_id,
      'kind', old_f.kind,
      'old_file_name', old_f.file_name,
      'new_file_name', trim(p_new_name),
      'new_version', next_ver
    )
  );

  if a.status = 'editor1_review' then
    perform private.notify(
      private.role_ids(array['primary_editor']::public.app_role[]),
      old_f.article_id,
      private.title_of(old_f.article_id) || ' için yazar bir dosyayı güncelledi: ' || trim(p_new_name)
    );
  end if;

  return old_f.path;
end $$;

-- 3) Storage silme politikası: yazarlar yalnızca RPC ile kaydı silinmiş kendi yazar dosyalarını temizleyebilir
drop policy if exists "article files delete" on storage.objects;
create policy "article files delete" on storage.objects for delete to authenticated
  using (
    bucket_id = 'articles'
    and (
      public.has_role('primary_editor')
      or (
        public.is_article_author(((storage.foldername(name))[1])::uuid)
        and (name like '%/manuscript-%' or name like '%/response-%')
        and not exists (select 1 from public.article_files af where af.path = name)
      )
    )
  );

revoke execute on function
  public.delete_author_file(uuid),
  public.replace_author_file(uuid, text, text)
from public, anon;

grant execute on function
  public.delete_author_file(uuid),
  public.replace_author_file(uuid, text, text)
to authenticated;


-- =====================================================================
-- 010: 1. Editör ve 2. Editör kendi makalelerinde de editör onayı verebilir.
--      (Kendi makalesine hakem olarak atanamama kuralı aynen korunur.)
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

create or replace function public.editor_decide(p_article uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; stage text;
begin
  a := private.get_article(p_article);

  if a.status = 'editor1_review' then
    if not public.has_role('primary_editor') then raise exception 'Bu aşama Birincil Editör yetkisi gerektirir.'; end if;
    stage := 'Birincil Editör';
  elsif a.status = 'editor2_review' then
    if not public.has_role('secondary_editor') then raise exception 'Bu aşama İkincil Editör yetkisi gerektirir.'; end if;
    stage := 'İkincil Editör';
  else
    raise exception 'Makale editör onayı aşamasında değil.';
  end if;

  if not p_approve then
    if coalesce(trim(p_note), '') = '' then raise exception 'Revizyon notu zorunludur.'; end if;
    update public.articles set status = 'editor_revision', updated_at = now() where id = p_article;
    perform private.log(p_article, stage || ' revizyon istedi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için ' || stage || ' revizyon istedi.');
  elsif a.status = 'editor1_review' then
    update public.articles set status = 'editor2_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Birincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['secondary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' İkincil Editör onayınızı bekliyor.');
  else
    update public.articles set status = 'reviewer_assignment', updated_at = now() where id = p_article;
    perform private.log(p_article, 'İkincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' iki editörden de onay aldı, hakem ataması bekleniyor.');
  end if;
end $$;

revoke execute on function public.editor_decide(uuid, boolean, text) from public, anon;
grant execute on function public.editor_decide(uuid, boolean, text) to authenticated;


-- =====================================================================
-- 011: Sisteme girilen her makale doğrudan Makale Listesi'nde (publications)
--      görünür; iç onay aşamaları ve dergiye hazır olup olmadığı etiketlenir.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

-- Makale durumunu Makale Listesi durum metnine ve açıklamasına çeviren yardımcı
create or replace function private.publication_status_for(
  p_status public.article_status,
  p_already_sent boolean default false
) returns table (pub_status text, pub_note text)
language sql immutable as $$
  select
    case
      when p_status = 'submitted' and p_already_sent then 'Değerlendirmede'
      when p_status = 'draft' then 'Taslak (Onay Bekliyor)'
      when p_status = 'editor1_review' then '1. Editör Onayında'
      when p_status = 'editor2_review' then '2. Editör Onayında'
      when p_status = 'editor_revision' then 'Editör Revizyonunda'
      when p_status = 'reviewer_assignment' then 'Hakem Ataması Bekleniyor'
      when p_status = 'under_review' then 'İç Hakem Değerlendirmesinde'
      when p_status = 'reviewer_revision' then 'İç Hakem Revizyonunda'
      when p_status = 'submit_window' then 'Submit İzni Açık (Onaylandı)'
      when p_status = 'submit_expired' then 'Submit İzni Süresi Doldu'
      when p_status = 'submit_declared' then 'Gönderim Bildirildi'
      when p_status = 'submitted' then 'Dergiye Gönderildi'
      when p_status in ('journal_revision', 'journal_revision_done') then 'Revizyon'
      when p_status = 'journal_rejected' then 'Red'
      when p_status = 'rework' then 'Yeni Dergi İçin Düzenleniyor'
      when p_status = 'accepted' then 'Kabul'
      when p_status = 'archived' then 'Arşivlendi'
      else 'Taslak (Onay Bekliyor)'
    end,
    case
      when p_status = 'submitted' and p_already_sent then 'Revizyon dergiye gönderildi.'
      when p_status = 'draft' then 'Henüz onaylardan geçmedi (taslak).'
      when p_status = 'editor1_review' then 'Henüz tüm onaylardan geçmedi — Birincil Editör onayı bekleniyor.'
      when p_status = 'editor2_review' then 'Henüz tüm onaylardan geçmedi — İkincil Editör onayı bekleniyor.'
      when p_status = 'editor_revision' then 'Henüz tüm onaylardan geçmedi — editör revizyonu yazarda.'
      when p_status = 'reviewer_assignment' then 'Henüz tüm onaylardan geçmedi — 3 iç hakem ataması bekleniyor.'
      when p_status = 'under_review' then 'Henüz tüm onaylardan geçmedi — iç hakem değerlendirmesinde.'
      when p_status = 'reviewer_revision' then 'Henüz tüm onaylardan geçmedi — iç hakem revizyonu yazarda.'
      when p_status = 'submit_window' then 'Tüm iç onaylardan geçti — 24 saatlik submit izni açık.'
      when p_status = 'submit_expired' then 'Tüm iç onaylardan geçti — submit izni süresi doldu.'
      when p_status = 'submit_declared' then 'Tüm iç onaylardan geçti — yazar gönderim bildirimi yaptı.'
      when p_status = 'submitted' then 'Dergiye gönderildi.'
      when p_status in ('journal_revision', 'journal_revision_done') then 'Dergiden revizyon geldi.'
      when p_status = 'journal_rejected' then 'Dergi makaleyi reddetti.'
      when p_status = 'rework' then 'Yeni dergi için düzenleniyor.'
      when p_status = 'accepted' then 'Makale kabul edildi.'
      when p_status = 'archived' then 'Makale arşivlendi.'
      else null
    end
$$;

-- Makale oluşturulduğunda veya temel alanları/durumu değiştiğinde Makale Listesi'ni senkronize et
create or replace function private.sync_publication()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  existing_pub public.publications;
  already_sent boolean := false;
  st text;
  nt text;
  first_author text;
  new_sent_date date;
begin
  if current_setting('noron.skip_pub_sync', true) = '1' then
    return new;
  end if;

  select * into existing_pub from public.publications where article_id = new.id;

  if existing_pub.id is not null
     and existing_pub.sent_date is not null
     and existing_pub.journal is not distinct from new.journal_name then
    already_sent := true;
  end if;

  select pub_status, pub_note into st, nt
    from private.publication_status_for(new.status, already_sent);

  select name into first_author
    from public.article_authors
   where article_id = new.id
   order by position
   limit 1;

  if new.status = 'submitted' then
    if existing_pub.id is not null
       and existing_pub.sent_date is not null
       and existing_pub.journal is not distinct from new.journal_name then
      new_sent_date := existing_pub.sent_date;
    else
      new_sent_date := current_date;
    end if;
  else
    new_sent_date := existing_pub.sent_date;
  end if;

  insert into public.publications as p
    (article_id, title, sent_date, journal, author_name, status, note, quartile, indexes)
  values (
    new.id,
    new.title,
    new_sent_date,
    new.journal_name,
    first_author,
    st,
    nt,
    new.journal_quartile,
    new.journal_indexes
  )
  on conflict (article_id) do update set
    title = excluded.title,
    sent_date = excluded.sent_date,
    journal = coalesce(excluded.journal, p.journal),
    quartile = coalesce(excluded.quartile, p.quartile),
    indexes = coalesce(excluded.indexes, p.indexes),
    author_name = coalesce(excluded.author_name, p.author_name),
    status = excluded.status,
    note = case
      when tg_op = 'UPDATE' and new.status is distinct from old.status then excluded.note
      else coalesce(p.note, excluded.note)
    end,
    updated_at = now();

  return new;
end $$;

drop trigger if exists on_article_status_publication on public.articles;
create trigger on_article_status_publication
  after insert or update of title, status, journal_name, journal_quartile, journal_indexes on public.articles
  for each row execute function private.sync_publication();

-- 1. yazar eklendiğinde veya değiştiğinde Makale Listesi'ndeki Sorumlu Yazar alanını güncelle
create or replace function private.sync_publication_author()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  aid uuid;
  first_author text;
begin
  aid := coalesce(new.article_id, old.article_id);
  select name into first_author
    from public.article_authors
   where article_id = aid
   order by position
   limit 1;

  update public.publications
     set author_name = coalesce(first_author, author_name),
         updated_at = now()
   where article_id = aid;
  return coalesce(new, old);
end $$;

drop trigger if exists on_article_author_publication on public.article_authors;
create trigger on_article_author_publication
  after insert or update or delete on public.article_authors
  for each row execute function private.sync_publication_author();

-- open_publication_revision: mevcut Makale Listesi satırına bağlanırken çift kayıt oluşturma
create or replace function public.open_publication_revision(
  p_publication uuid,
  p_author_id uuid,
  p_note text default null,
  p_deadline timestamptz default null,
  p_revision_type text default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  pub public.publications;
  prof public.profiles;
  art public.articles;
  aid uuid;
  rev_label text;
  deadline_str text;
begin
  if not public.has_role('primary_editor') then
    raise exception 'Makale listesinden dergi revizyonunu yalnızca Birincil Editör açabilir.';
  end if;

  select * into pub from public.publications where id = p_publication for update;
  if not found then
    raise exception 'Makale listesi kaydı bulunamadı.';
  end if;

  if p_deadline is not null and p_deadline < now() then
    raise exception 'Revizyon son tarihi geçmiş bir tarih olamaz.';
  end if;

  if pub.article_id is not null then
    select * into art from public.articles where id = pub.article_id for update;
    if found then
      if art.status = 'submitted' then
        perform public.journal_response(art.id, 'revision', p_note, p_deadline, p_revision_type);
        return art.id;
      elsif art.status = 'journal_revision' then
        raise exception 'Bu makale zaten dergi revizyonu aşamasında.';
      else
        raise exception 'Bu makale mevcut durumunda (''%'') dergi revizyonuna açılamaz.', art.status;
      end if;
    end if;
  end if;

  if p_author_id is null then
    raise exception 'Lütfen sistemde kayıtlı sorumlu yazarı seçin.';
  end if;
  select * into prof from public.profiles where id = p_author_id;
  if not found then
    raise exception 'Seçilen sorumlu yazar sistemde bulunamadı.';
  end if;

  -- Mevcut publications satırını bağlayacağımız için insert trigger'ında yeni satır açma
  perform set_config('noron.skip_pub_sync', '1', true);

  insert into public.articles (
    title,
    abstract,
    owner_id,
    status,
    journal_name,
    journal_quartile,
    journal_indexes,
    journal_deadline
  ) values (
    pub.title,
    coalesce(nullif(trim(pub.note), ''), 'Makale listesinden dergi revizyonu için aktarıldı.'),
    p_author_id,
    'journal_revision',
    nullif(trim(coalesce(pub.journal, '')), ''),
    nullif(trim(coalesce(pub.quartile, '')), ''),
    nullif(trim(coalesce(pub.indexes, '')), ''),
    p_deadline
  ) returning id into aid;

  insert into public.article_authors (article_id, position, user_id, name)
  values (
    aid,
    1,
    p_author_id,
    coalesce(nullif(trim(prof.full_name), ''), nullif(trim(coalesce(pub.author_name, '')), ''), prof.email)
  );

  update public.publications
     set article_id = aid,
         status = 'Revizyon',
         note = coalesce(nullif(trim(coalesce(p_note, '')), ''), 'Dergiden revizyon geldi.'),
         updated_at = now()
   where id = p_publication;

  rev_label := case nullif(trim(coalesce(p_revision_type, '')), '')
    when 'major' then 'Dergi revizyonu (Major)'
    when 'minor' then 'Dergi revizyonu (Minor)'
    else 'Dergi revizyonu'
  end;
  deadline_str := case when p_deadline is not null
    then ' — son tarih: ' || to_char(p_deadline at time zone 'Europe/Istanbul', 'DD.MM.YYYY HH24:MI')
    else ''
  end;

  perform private.log(aid, rev_label || ' — Makale Listesinden yazara düzenlemeye açıldı' || deadline_str, p_note);
  perform private.notify(
    array[p_author_id],
    aid,
    '"' || pub.title || '" için Birincil Editör Makale Listesinden dergi revizyonu başlattı. Makale düzenlemeye açıldı; dergi şablonu, dosyalar ve notları inceleyin.'
  );

  return aid;
end $$;

revoke execute on function public.open_publication_revision(uuid, uuid, text, timestamptz, text) from public, anon;
grant execute on function public.open_publication_revision(uuid, uuid, text, timestamptz, text) to authenticated;

-- Sistemde hâlihazırda bulunan (onay sürecindeki dahil) tüm makaleleri Makale Listesi'ne ekle
insert into public.publications (article_id, title, sent_date, journal, author_name, status, note, quartile, indexes)
select
  a.id,
  a.title,
  case when a.status in ('submitted', 'journal_revision', 'journal_revision_done', 'journal_rejected', 'accepted')
       then a.updated_at::date else null end,
  a.journal_name,
  (select name from public.article_authors where article_id = a.id order by position limit 1),
  ps.pub_status,
  ps.pub_note,
  a.journal_quartile,
  a.journal_indexes
from public.articles a
cross join lateral private.publication_status_for(a.status, false) ps
where not exists (select 1 from public.publications p where p.article_id = a.id);

revoke execute on function
  private.publication_status_for(public.article_status, boolean),
  private.sync_publication(),
  private.sync_publication_author()
from public, anon, authenticated;


-- =====================================================================
-- 012: Makale silmede zorunlu gerekçe şartını kaldır (eski sade silme akışı)
--      Güvenlik katmanları (XSS, Storage MIME, kör hakemlik RLS, arka plan
--      güvenlik logu) aynen korunur.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

create or replace function public.delete_article(p_article uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  authors uuid[];
  author_names text[];
  ev_count int;
  clean_reason text;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then
    raise exception 'Makaleyi yalnızca Birincil Editör silebilir.';
  end if;

  clean_reason := nullif(trim(coalesce(p_reason, '')), '');
  authors := private.author_ids(p_article);
  select array_agg(name order by position) into author_names from public.article_authors where article_id = p_article;
  select count(*) into ev_count from public.article_events where article_id = p_article;

  perform private.audit(
    'article',
    p_article::text,
    'ARTICLE_DELETE',
    '"' || a.title || '" makalesi silindi' || coalesce(' — ' || clean_reason, ''),
    jsonb_build_object(
      'title', a.title,
      'status', a.status,
      'journal_name', a.journal_name,
      'authors', author_names,
      'events_count', ev_count,
      'reason', clean_reason
    )
  );

  delete from public.articles where id = p_article;
  perform private.notify(
    authors,
    null,
    '"' || a.title || '" başlıklı makale Birincil Editör tarafından silindi.'
  );
end $$;

revoke execute on function public.delete_article(uuid, text) from public, anon;
grant execute on function public.delete_article(uuid, text) to authenticated;


-- =====================================================================
-- 013: Editör onayını geri çekme (editor_withdraw_approval)
--   - 1. Editör: makale henüz editor2_review iken editor1_review'a geri alabilir.
--   - 2. Editör: makale henüz reviewer_assignment iken editor2_review'a geri alabilir.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

create or replace function public.editor_withdraw_approval(
  p_article uuid,
  p_note text default null
) returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);

  if a.status = 'editor2_review' then
    if not public.has_role('primary_editor') then
      raise exception 'Bu onayı yalnızca Birincil Editör geri çekebilir.';
    end if;
    update public.articles set status = 'editor1_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Birincil Editör onayını geri çekti', p_note);
    perform private.notify(
      private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article,
      private.title_of(p_article) || ' için Birincil Editör onayını geri çekti.'
    );
  elsif a.status = 'reviewer_assignment' then
    if not public.has_role('secondary_editor') then
      raise exception 'Bu onayı yalnızca İkincil Editör geri çekebilir.';
    end if;
    update public.articles set status = 'editor2_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'İkincil Editör onayını geri çekti', p_note);
    perform private.notify(
      private.role_ids(array['primary_editor']::public.app_role[]),
      p_article,
      private.title_of(p_article) || ' için İkincil Editör onayını geri çekti.'
    );
  else
    raise exception 'Onay yalnızca bir sonraki aşama henüz tamamlanmadan geri çekilebilir.';
  end if;
end $$;

revoke execute on function public.editor_withdraw_approval(uuid, text) from public, anon;
grant execute on function public.editor_withdraw_approval(uuid, text) to authenticated;


-- =====================================================================
-- 014: Genişletilmiş editör onayı / süreç geri çekme
--      Editörler makaleyi editor2_review, reviewer_assignment, under_review,
--      submit_window, submit_expired ve submit_declared aşamalarından
--      seçilen önceki aşamaya (editor1_review, editor2_review,
--      reviewer_assignment veya editor_revision) geri çekebilir.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

drop function if exists public.editor_withdraw_approval(uuid, text);

create or replace function public.editor_withdraw_approval(
  p_article uuid,
  p_note text default null,
  p_target text default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  target_status public.article_status;
  target_label text;
  old_reviewers uuid[];
  is_primary boolean := public.has_role('primary_editor');
  is_secondary boolean := public.has_role('secondary_editor');
begin
  a := private.get_article(p_article);

  if not (is_primary or is_secondary) then
    raise exception 'Bu işlemi yalnızca editörler yapabilir.';
  end if;

  if a.status not in ('editor2_review', 'reviewer_assignment', 'under_review', 'submit_window', 'submit_expired', 'submit_declared') then
    raise exception 'Makale bu aşamadayken onaydan geri çekilemez.';
  end if;

  -- Aşama bazlı yetki kontrolü
  if a.status = 'editor2_review' and not is_primary then
    raise exception 'Bu onayı yalnızca Birincil Editör geri çekebilir.';
  end if;
  if a.status in ('submit_window', 'submit_expired', 'submit_declared') and not is_primary then
    raise exception 'Submit aşamasındaki makaleyi yalnızca Birincil Editör geri çekebilir.';
  end if;

  -- Varsayılan hedef belirle (p_target verilmediyse bir önceki aşama)
  if p_target is null or trim(p_target) = '' then
    target_status := case a.status
      when 'editor2_review' then 'editor1_review'::public.article_status
      when 'reviewer_assignment' then (case when is_secondary and not is_primary then 'editor2_review' else 'editor1_review' end)::public.article_status
      else 'editor1_review'::public.article_status
    end;
  else
    if p_target not in ('editor1_review', 'editor2_review', 'reviewer_assignment', 'editor_revision') then
      raise exception 'Geçersiz hedef aşama.';
    end if;
    target_status := p_target::public.article_status;
  end if;

  -- Mantıksal geçiş kontrolleri
  if a.status = 'editor2_review' and target_status not in ('editor1_review', 'editor_revision') then
    raise exception 'Bu aşamadan yalnızca Birincil Editör onayına veya editör revizyonuna geri çekilebilir.';
  end if;
  if a.status = 'reviewer_assignment' and target_status = 'reviewer_assignment' then
    raise exception 'Makale zaten hakem ataması aşamasında.';
  end if;
  if target_status = 'editor_revision' and coalesce(trim(p_note), '') = '' then
    raise exception 'Yazara revizyona göndermek için not zorunludur.';
  end if;

  -- Hakem değerlendirmesinden / sonrasından geri çekiliyorsa mevcut hakem atamalarını temizle
  if a.status in ('under_review', 'submit_window', 'submit_expired', 'submit_declared') then
    select array_agg(reviewer_id) into old_reviewers
      from public.reviewer_assignments
     where article_id = p_article;
    delete from public.reviewer_assignments where article_id = p_article;
  end if;

  update public.articles
     set status = target_status,
         review_deadline = case when target_status in ('editor1_review', 'editor2_review', 'reviewer_assignment', 'editor_revision') then null else review_deadline end,
         review_overdue_notified = false,
         submit_deadline = null,
         updated_at = now()
   where id = p_article;

  target_label := case target_status
    when 'editor1_review' then 'Birincil Editör onayına'
    when 'editor2_review' then 'İkincil Editör onayına'
    when 'reviewer_assignment' then 'Hakem atamasına'
    when 'editor_revision' then 'Yazara (Editör revizyonuna)'
    else target_status::text
  end;

  perform private.log(p_article, 'Editör makaleyi onaydan/süreçten geri çekti → ' || target_label, p_note);

  -- İlgili kişilere bildirim gönder
  perform private.notify(
    coalesce(old_reviewers, array[]::uuid[])
      || private.author_ids(p_article)
      || private.role_ids(array['primary_editor', 'secondary_editor']::public.app_role[]),
    p_article,
    private.title_of(p_article) || ' editör tarafından geri çekildi (' || target_label || ').'
  );
end $$;

revoke execute on function public.editor_withdraw_approval(uuid, text, text) from public, anon;
grant execute on function public.editor_withdraw_approval(uuid, text, text) to authenticated;


-- Başlangıç rolleri: supabase/roles.local.sql (örnek: supabase/roles.example.sql)
-- Yazar Bilgileri ve eski Makale Listesi: supabase/data.local.sql (örnek: supabase/data.example.sql)
