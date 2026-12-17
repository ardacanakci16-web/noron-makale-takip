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
  journal_revision: { label: "Dergiden revize (yazarda)", tone: "amber" },
  journal_revision_done: { label: "Dergi revizyonu tamamlandı", tone: "teal" },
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

export const FILE_KIND_LABELS: Record<ArticleFile["kind"], string> = {
  manuscript: "Makale PDF",
  editor_note: "Editör dosyası",
  reviewer_file: "Hakem dosyası",
  journal_file: "Dergi hakem/revize dosyası",
  response: "Yanıt mektubu",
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
