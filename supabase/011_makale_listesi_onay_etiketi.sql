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
