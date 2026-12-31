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
