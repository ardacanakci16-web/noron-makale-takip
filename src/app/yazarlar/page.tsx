"use client";

import { useAuth } from "@/components/AuthProvider";
import { RecordManager, type FieldDef } from "@/components/RecordManager";
import { safeOrcid } from "@/lib/constants";
import type { Researcher } from "@/lib/types";

const FIELDS: FieldDef<Researcher>[] = [
  { key: "full_name", label: "İsim - Soyisim", required: true, width: "w-[18%]", cellClass: "font-medium text-slate-900" },
  {
    key: "orcid",
    label: "ORCID",
    placeholder: "0000-0000-0000-0000",
    width: "w-[15%]",
    cellClass: "font-mono text-xs",
    render: (r) => {
      const valid = safeOrcid(r.orcid);
      if (valid) {
        return (
          <a href={`https://orcid.org/${valid}`} target="_blank" rel="noopener noreferrer" className="text-indigo-700 hover:underline">
            {valid}
          </a>
        );
      }
      return r.orcid ? <span>{r.orcid}</span> : <span className="text-slate-400">—</span>;
    },
  },
  { key: "email", label: "E-posta", width: "w-[26%]" },
  { key: "institution", label: "Kurum", type: "textarea" },
];

export default function ResearchersPage() {
  const { isEditor } = useAuth();
  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-slate-900">Yazar Bilgileri</h1>
        <p className="mt-1 text-sm text-slate-500">
          Merkezdeki araştırmacıların ORCID, e-posta ve kurum bilgileri.
          {isEditor ? " Editör olarak kayıtları ekleyip düzenleyebilirsiniz." : " Bilgileri yalnızca editörler değiştirebilir."}
        </p>
      </div>
      <RecordManager<Researcher>
        table="researchers"
        fields={FIELDS}
        canEdit={isEditor}
        orderBy="full_name"
        itemLabel="Kişi"
        searchKeys={["full_name", "orcid", "email", "institution"]}
      />
    </div>
  );
}
