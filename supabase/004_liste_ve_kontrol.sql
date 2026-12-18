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
