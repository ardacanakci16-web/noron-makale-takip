-- =====================================================================
-- 007: Dergi revizyonu sonrası tam onay süreci
--      Yazar dergi revizyonunu gönderdiğinde makale doğrudan Birincil Editör
--      onayına (editor1_review) geçer; oradan İkincil Editör → 3 İç Hakem →
--      24 saatlik submit izni → Submitlenmiştir akışı işler.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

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

-- Önceki akıştan journal_revision_done durumunda kalmış makale varsa Birincil Editör onayına al
update public.articles
   set status = 'editor1_review',
       updated_at = now()
 where status = 'journal_revision_done';

revoke execute on function public.author_submit(uuid, text, text[]) from public, anon;
grant execute on function public.author_submit(uuid, text, text[]) to authenticated;
