"use client";

import { UPLOAD_CHECKLIST } from "@/lib/constants";

export type Checks = Record<string, boolean>;

export const checklistDone = (c: Checks) => UPLOAD_CHECKLIST.every((i) => c[i.key]);
export const checkedKeys = (c: Checks) => UPLOAD_CHECKLIST.filter((i) => c[i.key]).map((i) => i.key);

/** Makale gönderilmeden önce işaretlenmesi zorunlu kontrol listesi */
export function UploadChecklist({ checks, setChecks }: { checks: Checks; setChecks: (c: Checks) => void }) {
  const done = UPLOAD_CHECKLIST.filter((i) => checks[i.key]).length;
  return (
    <div className="space-y-3">
      <div className="flex items-center justify-between text-sm">
        <span className="text-slate-600">Gönderimden önce tüm maddeleri kontrol edip işaretleyin.</span>
        <span className={`font-medium ${done === UPLOAD_CHECKLIST.length ? "text-emerald-700" : "text-slate-500"}`}>
          {done}/{UPLOAD_CHECKLIST.length}
        </span>
      </div>
      <ul className="space-y-2">
        {UPLOAD_CHECKLIST.map((c, i) => (
          <li key={c.key}>
            <label className="flex cursor-pointer gap-3 rounded-lg border border-slate-200 p-3 text-sm hover:bg-slate-50">
              <input
                type="checkbox"
                className="mt-0.5 h-4 w-4 shrink-0 accent-indigo-600"
                checked={!!checks[c.key]}
                onChange={(e) => setChecks({ ...checks, [c.key]: e.target.checked })}
              />
              <span>
                <span className="font-medium text-slate-500">{i + 1}.</span> {c.label}
              </span>
            </label>
          </li>
        ))}
      </ul>
    </div>
  );
}
