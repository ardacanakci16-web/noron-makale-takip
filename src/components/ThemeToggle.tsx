"use client";

/** Açık/karanlık mod düğmesi. Tercih tarayıcıda saklanır; layout.tsx sayfa çizilmeden önce uygular. */
export function ThemeToggle({ className = "" }: { className?: string }) {
  function toggle() {
    const dark = document.documentElement.classList.toggle("dark");
    try {
      localStorage.setItem("noron-theme", dark ? "dark" : "light");
    } catch {
      // Depolama kapalıysa tercih yalnızca bu sayfada geçerli olur
    }
  }

  return (
    <button
      type="button"
      onClick={toggle}
      title="Açık / karanlık mod"
      aria-label="Açık / karanlık mod"
      className={`shrink-0 rounded-lg p-2 text-slate-600 hover:bg-slate-100 ${className}`}
    >
      <svg className="h-5 w-5 dark:hidden" fill="none" stroke="currentColor" strokeWidth={1.8} viewBox="0 0 24 24">
        <path strokeLinecap="round" strokeLinejoin="round" d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z" />
      </svg>
      <svg className="hidden h-5 w-5 dark:block" fill="none" stroke="currentColor" strokeWidth={1.8} viewBox="0 0 24 24">
        <circle cx="12" cy="12" r="4" />
        <path strokeLinecap="round" d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4" />
      </svg>
    </button>
  );
}
