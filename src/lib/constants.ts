import type { ArticleFile, Role, Status } from "./types";

export const ROLE_LABELS: Record<Role, string> = {
  admin: "Admin",
  researcher: "Araştırmacı",
  primary_editor: "Birincil Editör",
  secondary_editor: "İkincil Editör",
  reviewer: "Hakem",
};

export const ASSIGNABLE_ROLES: Role[] = ["primary_editor", "secondary_editor", "reviewer", "admin"];

type Tone = "gray" | "blue" | "amber" | "violet" | "green" | "red" | "teal";

export const STATUS_INFO: Record<Status, { label: string; tone: Tone }> = {
  draft: { label: "Taslak (PDF bekleniyor)", tone: "gray" },
  editor1_review: { label: "Birincil Editör onayında", tone: "blue" },
  editor2_review: { label: "İkincil Editör onayında", tone: "blue" },
  editor_revision: { label: "Editör revizyonu (yazarda)", tone: "amber" },
  reviewer_assignment: { label: "Hakem ataması bekleniyor", tone: "violet" },
  under_review: { label: "Hakem değerlendirmesinde", tone: "violet" },
  reviewer_revision: { label: "Hakem revizyonu (yazarda)", tone: "amber" },
  submit_window: { label: "Submit izni açık (24 saat)", tone: "teal" },
  submit_expired: { label: "Submit izni süresi doldu", tone: "red" },
  submit_declared: { label: "Gönderim bildirildi", tone: "teal" },
  submitted: { label: "Submitlenmiştir", tone: "green" },
  journal_revision: { label: "Dergi revizyonu (yazarda)", tone: "amber" },
  journal_revision_done: { label: "Dergi revizyonu (1. Editör onayında)", tone: "blue" },
  journal_rejected: { label: "Dergiden red", tone: "red" },
  rework: { label: "Yeni dergi için düzenleniyor", tone: "amber" },
  accepted: { label: "Kabul Edilmiştir", tone: "green" },
  archived: { label: "Arşivlendi", tone: "gray" },
};

export const TONE_CLASSES: Record<Tone, string> = {
  gray: "bg-slate-100 text-slate-700 ring-slate-200",
  blue: "bg-blue-50 text-blue-700 ring-blue-200",
  amber: "bg-amber-50 text-amber-800 ring-amber-200",
  violet: "bg-violet-50 text-violet-700 ring-violet-200",
  green: "bg-emerald-50 text-emerald-700 ring-emerald-200",
  red: "bg-rose-50 text-rose-700 ring-rose-200",
  teal: "bg-teal-50 text-teal-700 ring-teal-200",
};

/** Yazarın işlem yapması gereken durumlar */
export const AUTHOR_ACTION_STATUSES: Status[] = [
  "draft",
  "editor_revision",
  "reviewer_revision",
  "submit_window",
  "journal_revision",
  "rework",
];

export const CHECKLIST = [
  { key: "compiled", label: "Makale son haliyle derlendi ve PDF hatasız oluşturuldu." },
  { key: "author_order", label: "Yazar sırası tüm yazarlarca onaylandı ve doğru." },
  { key: "corresponding", label: "Corresponding author olarak merkezimizin akademisyeni belirtildi." },
  { key: "journal_format", label: "Makale hedef derginin formatına ve şablonuna uygun." },
  { key: "references", label: "Kaynakça, şekiller ve tablolar kontrol edildi." },
] as const;

/** Yazarın makaleyi her gönderişinde (ilk gönderim ve revizyonlar) işaretlemesi gereken maddeler */
export const UPLOAD_CHECKLIST = [
  { key: "template", label: "Kullanılan şablon, gönderilmesi hedeflenen derginin güncel şablonu." },
  { key: "authors_clear", label: "Yazarların bu makalenin yazarları olduğu net." },
  { key: "author_info", label: "Şablonda yazarlar için istenen bilgiler (kurum e-postası, ORCID, kurum bilgisi) doğru." },
  { key: "abstract_limit", label: "Abstract'ın kelime sınırı varsa abstract bu sınıra uygun." },
  { key: "refs_real", label: "Kaynakçadaki atıfların hepsi gerçek kaynaklar." },
  { key: "refs_cited", label: "Kaynakların hepsine makalede atıf yapılmış." },
  { key: "items_cited", label: "Makaledeki denklem, görsel, tablo vb. öğelere metinde atıf yapılmış." },
  { key: "figures_not_ai", label: "Makaledeki görsel, şekil ve grafikler yapay zekadan alınmış gibi durmuyor." },
  { key: "figure_dpi", label: "Görsellerin dpi değeri şablonda belirtilen şartlara uygun." },
  { key: "title_ai", label: "Başlıkta yapay zeka (ya da bir yapay zeka yöntemi) geçiyor." },
  { key: "ref_count", label: "65 atıf sayısı sağlanmış." },
  { key: "abstract_numbers", label: "Abstract'ta sayısal veri var." },
  { key: "intro_paragraph", label: "Başlık ve alt başlıklardan sonra doğrudan başka bir alt başlık, görsel ya da tablo gelmiyor; önce bir giriş paragrafı var." },
] as const;

/** Makale Listesi durumları (iç onay aşamaları + dergi aşamaları) */
export const PUB_STATUSES: { label: string; tone: Tone; stage: "unapproved" | "approved" | "journal" }[] = [
  { label: "Taslak (Onay Bekliyor)", tone: "gray", stage: "unapproved" },
  { label: "1. Editör Onayında", tone: "blue", stage: "unapproved" },
  { label: "2. Editör Onayında", tone: "blue", stage: "unapproved" },
  { label: "Editör Revizyonunda", tone: "amber", stage: "unapproved" },
  { label: "Hakem Ataması Bekleniyor", tone: "violet", stage: "unapproved" },
  { label: "İç Hakem Değerlendirmesinde", tone: "violet", stage: "unapproved" },
  { label: "İç Hakem Revizyonunda", tone: "amber", stage: "unapproved" },
  { label: "Yeni Dergi İçin Düzenleniyor", tone: "amber", stage: "unapproved" },
  { label: "Yazım Aşamasında", tone: "gray", stage: "unapproved" },
  { label: "Yazıldı", tone: "blue", stage: "unapproved" },
  { label: "Submit İzni Açık (Onaylandı)", tone: "teal", stage: "approved" },
  { label: "Submit İzni Süresi Doldu", tone: "red", stage: "approved" },
  { label: "Gönderim Bildirildi", tone: "teal", stage: "approved" },
  { label: "Dergiye Gönderildi", tone: "violet", stage: "journal" },
  { label: "Değerlendirmede", tone: "amber", stage: "journal" },
  { label: "Revizyon", tone: "teal", stage: "journal" },
  { label: "Red", tone: "red", stage: "journal" },
  { label: "Kabul", tone: "green", stage: "journal" },
  { label: "Arşivlendi", tone: "gray", stage: "journal" },
];

export const QUARTILES = ["Q1", "Q2", "Q3", "Q4", "Q1-Q2", "Q2-Q3", "Q3-Q4"];

export const FILE_KIND_LABELS: Record<ArticleFile["kind"], string> = {
  manuscript: "Makale PDF",
  editor_note: "Editör dosyası",
  reviewer_file: "Hakem dosyası",
  journal_file: "Dergi hakem/revize dosyası",
  journal_template: "Dergi şablonu",
  response: "Yanıt / revizyon dosyası",
};

export function fmtDate(iso: string | null | undefined) {
  if (!iso) return "-";
  return new Date(iso).toLocaleString("tr-TR", {
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}

export function remaining(iso: string | null | undefined, now: number) {
  if (!iso) return null;
  const ms = new Date(iso).getTime() - now;
  if (ms <= 0) return { text: "Süre doldu", overdue: true };
  const d = Math.floor(ms / 86400000);
  const h = Math.floor((ms % 86400000) / 3600000);
  const m = Math.floor((ms % 3600000) / 60000);
  const text = d > 0 ? `${d} gün ${h} saat kaldı` : h > 0 ? `${h} saat ${m} dk kaldı` : `${m} dk kaldı`;
  return { text, overdue: false, urgent: ms < 86400000 * 2 };
}

export function isEduTr(email: string) {
  return /^[^\s@]+@[^\s@]+\.edu\.tr$/i.test(email.trim());
}

/** Yalnızca http:// veya https:// protokolüne izin verir (XSS koruması) */
export function safeHttpUrl(url: string | null | undefined): string | null {
  if (!url) return null;
  try {
    const u = new URL(url.trim());
    return u.protocol === "http:" || u.protocol === "https:" ? u.toString() : null;
  } catch {
    return null;
  }
}

/** Geçerli ORCID biçimini (0000-0000-0000-000X) doğrular */
export function safeOrcid(orcid: string | null | undefined): string | null {
  if (!orcid) return null;
  const clean = orcid.trim();
  return /^\d{4}-\d{4}-\d{4}-\d{3}[\dX]$/i.test(clean) ? clean : null;
}
