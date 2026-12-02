"use client";

import { usePathname } from "next/navigation";
import { ShareIdeasButton } from "@/components/layout/ShareIdeasButton";

/** Branded footer — structural UI copy only, not editorial content. */
export function Footer({ ideasEmail = null }: { ideasEmail?: string | null }) {
  const pathname = usePathname();
  // See Navigation.tsx's identical guard for why: /admin has its own chrome.
  if (pathname?.startsWith("/admin")) return null;

  return (
    <footer className="border-t border-primary-800 bg-primary-900">
      <div className="mx-auto flex max-w-6xl flex-col gap-10 px-gutter py-20 md:flex-row md:items-start md:justify-between">
        <div className="max-w-sm">
          <p className="font-display text-2xl font-medium tracking-wide text-foreground">SPRINGBOARD</p>
          <p className="mt-4 font-body text-sm leading-relaxed text-foreground-muted">
            Springboard is PHD Nigeria&rsquo;s editorial platform — insights, people, and stories from
            across the agency.
          </p>
          <div className="mt-6">
            <ShareIdeasButton email={ideasEmail} />
          </div>
        </div>
      </div>

      <div className="border-t border-primary-800 px-gutter py-6">
        <p className="mx-auto max-w-6xl font-body text-xs text-foreground-muted">
          &copy; {new Date().getFullYear()} PHD Nigeria. Springboard.
        </p>
      </div>
    </footer>
  );
}
