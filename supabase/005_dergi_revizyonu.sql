-- =====================================================================
-- 005: Dergi Revizyonu akışı (1. Editör → Yazar → 1. Editör Onayı → 24s Submit İzni)
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

-- 1) Dosya türüne 'journal_template' (Dergi şablonu) ekle
alter table public.article_files drop constraint if exists article_files_kind_check;
alter table public.article_files add constraint article_files_kind_check
  check (kind in ('manuscript', 'editor_note', 'reviewer_file', 'journal_file', 'journal_template', 'response'));

-- 2) Dosya yükleme yetkileri (journal_template yalnızca Birincil Editör)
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

-- 3) Dergi yanıtı: revizyonu yalnızca Birincil Editör başlatabilir; son tarih isteğe bağlıdır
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

-- 4) Yazar: dergi revizyonunu tamamladığında Birincil Editör onayına gönderir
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
    perform private.log(p_article, 'Dergi revizyonu Birincil Editör onayına gönderildi', p_note);
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' için yazar dergi revizyonunu tamamladı, Birincil Editör onayınızı bekliyor.');
  else
    raise exception 'Makale bu aşamada gönderilemez.';
  end if;
end $$;

-- 5) Birincil Editör: dergi revizyonu onayı (24 saatlik submit izni açar) veya ek düzeltme talebi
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

-- 6) Global durum: Submitlenmiştir yalnızca yazarın gönderim bildirimi sonrası işaretlenir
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

-- 7) Makale Listesi senkronizasyonu: dergi revizyonu sonrası tekrar gönderimde "Değerlendirmede"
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
