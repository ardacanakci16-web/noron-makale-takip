-- =====================================================================
-- 006: Makale Listesi'ndeki (sonradan eklenen) makaleleri 1. Editörün
--      sorumlu yazara dergi revizyonu için düzenlemeye açabilmesi.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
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

  -- Zaten sistemdeki bir makaleye bağlıysa doğrudan dergi revizyonunu başlat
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

  -- Sistemden geçmeden sonradan eklenen kayıt: sorumlu yazar seçili olmalı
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
