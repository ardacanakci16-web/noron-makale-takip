"use client";

import Link from "next/link";
import { useAuth } from "@/components/AuthProvider";
import { RecordManager, type FieldDef } from "@/components/RecordManager";
import { PUB_STATUSES, QUARTILES, TONE_CLASSES } from "@/lib/constants";
import type { Publication } from "@/lib/types";

function PubBadge({ status }: { status: string }) {
  const tone = PUB_STATUSES.find((s) => s.label === status)?.tone ?? "gray";
  return (
    <span className={`inline-flex whitespace-nowrap rounded-full px-2.5 py-0.5 text-xs font-medium ring-1 ring-inset ${TONE_CLASSES[tone]}`}>
      {status}
    </span>
  );
}

const fmt = (d: string | null) => (d ? new Date(d + "T00:00:00").toLocaleDateString("tr-TR") : "—");

const FIELDS: FieldDef<Publication>[] = [
  {
    key: "title",
    label: "Makale",
    required: true,
    cellClass: "min-w-96 font-medium text-slate-900",
    render: (r) =>
      r.article_id ? (
        <Link href={`/articles/${r.article_id}`} className="hover:text-indigo-700 hover:underline">
          {r.title}
        </Link>
      ) : (
        r.title
      ),
  },
  { key: "sent_date", label: "Tarih", type: "date", cellClass: "whitespace-nowrap", render: (r) => fmt(r.sent_date) },
  { key: "journal", label: "Dergi", cellClass: "min-w-48" },
  { key: "author_name", label: "Sorumlu Yazar", cellClass: "whitespace-nowrap" },
  {
    key: "status",
    label: "Durum",
    type: "select",
    required: true,
    options: PUB_STATUSES.map((s) => s.label),
    render: (r) => <PubBadge status={r.status} />,
  },
  { key: "note", label: "Açıklama", cellClass: "min-w-56" },
  { key: "quartile", label: "Q", suggestions: QUARTILES, cellClass: "whitespace-nowrap" },
  { key: "indexes", label: "İndeks", placeholder: "SCIE, Scopus", cellClass: "min-w-32" },
];

export default function PublicationsPage() {
  const { isEditor } = useAuth();
  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-slate-900">Makale Listesi</h1>
        <p className="mt-1 text-sm text-slate-500">
          Dergiye gönderilen makaleler. Sistemdeki bir makale submitlendiğinde listeye otomatik eklenir ve dergi süreci
          ilerledikçe durumu güncellenir.
          {isEditor ? " Editör olarak kayıtları ekleyip düzenleyebilirsiniz." : ""}
        </p>
      </div>
      <RecordManager<Publication>
        table="publications"
        fields={FIELDS}
        canEdit={isEditor}
        orderBy="sent_date"
        ascending={false}
        itemLabel="Makale"
        searchKeys={["title", "journal", "author_name", "indexes"]}
        filter={{ key: "status", label: "Durum", options: PUB_STATUSES.map((s) => s.label) }}
      />
    </div>
  );
}
