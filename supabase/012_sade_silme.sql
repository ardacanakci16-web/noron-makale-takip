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
