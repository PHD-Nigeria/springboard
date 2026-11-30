import Image from "next/image";
import Link from "next/link";
import type { Content } from "@/content-types/types";
import { formatContentDate } from "@/lib/content/format";
import { MediaFallback } from "@/components/editorial/MediaFallback";

function Thumb({ content, sizes, className }: { content: Content; sizes: string; className: string }) {
  return (
    <div className={`relative overflow-hidden bg-surface ${className}`}>
      {content.coverImageUrl ? (
        <Image src={content.coverImageUrl} alt="" fill sizes={sizes} className="object-cover transition-transform duration-base ease-out group-hover:scale-[1.03]" />
      ) : (
        <MediaFallback seed={content.id} />
      )}
    </div>
  );
}

/** Lead tile used in the video slot when no video has been published: the lead story's cover with its headline. */
export function LeadTile({ content }: { content: Content }) {
  return (
    <Link href={content.href ?? "#"} className="group block border border-border bg-surface">
      <Thumb content={content} sizes="(min-width: 1024px) 58vw, 100vw" className="aspect-video" />
      <div className="px-4 pt-3 pb-4">
        {content.category && (
          <p className="mb-2 inline-block bg-secondary-400 px-2.5 py-1 font-body text-xs font-bold tracking-[0.18em] text-primary-900 uppercase">{content.category.name}</p>
        )}
        <h2 className="font-display text-2xl leading-tight font-semibold text-foreground group-hover:underline">{content.title}</h2>
        {content.summary && <p className="mt-2 line-clamp-2 font-body text-sm text-foreground-muted">{content.summary}</p>}
      </div>
    </Link>
  );
}

/** "Recent Posts": a fixed-height, scrollable list beside the video. Thumbnail, title and a short summary per row. */
export function RecentPosts({ stories }: { stories: Content[] }) {
  if (stories.length === 0) return null;
  return (
    <aside aria-labelledby="recent-posts-title">
      <h2 id="recent-posts-title" className="mb-3 font-body text-sm font-medium tracking-[0.2em] text-foreground uppercase">
        Recent Posts
      </h2>
      <ul tabIndex={0} aria-label="Recent posts, scrollable" className="max-h-[22rem] divide-y divide-border overflow-y-auto border border-border bg-surface lg:max-h-[26rem]">
        {stories.map((item) => (
          <li key={item.id}>
            <Link href={item.href ?? "#"} className="group flex items-start gap-4 p-3">
              <Thumb content={item} sizes="112px" className="aspect-[4/3] w-28 shrink-0" />
              <div className="min-w-0">
                <h3 className="font-display text-base leading-snug font-semibold text-foreground group-hover:underline">{item.title}</h3>
                {item.summary && <p className="mt-1 line-clamp-3 font-body text-sm leading-snug text-foreground-muted">{item.summary}</p>}
              </div>
            </Link>
          </li>
        ))}
      </ul>
    </aside>
  );
}

/** News Bites: a full-width banner linking to the news section, with the three newest bites underneath. */
export function NewsBitesBanner({ bites }: { bites: Content[] }) {
  return (
    <section aria-labelledby="news-bites-title" className="mx-auto max-w-6xl px-gutter py-section-md">
      <p className="mb-3 font-body text-sm font-medium tracking-[0.2em] text-foreground uppercase">News Bites</p>
      <Link href="/company-news" className="block bg-gradient-to-r from-primary-900 via-primary-700 to-primary-500 px-8 py-10 md:py-14">
        <h2 id="news-bites-title" className="font-display text-4xl font-semibold text-white">News Bites</h2>
        <p className="mt-2 font-body text-base text-white/85">Bite-sized updates from across PHD Nigeria.</p>
      </Link>
      {bites.length > 0 && (
        <ul className="grid grid-cols-1 divide-y divide-border border-b border-border md:grid-cols-3 md:divide-x md:divide-y-0">
          {bites.map((item) => (
            <li key={item.id}>
              <Link href={item.href ?? "#"} className="group block px-4 py-4 first:pl-0">
                {item.publishedAt && <p className="font-body text-xs text-foreground-muted">{formatContentDate(item.publishedAt)}</p>}
                <h3 className="mt-1 font-display text-base leading-snug font-semibold text-foreground group-hover:underline">{item.title}</h3>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

/** One card in "More Posts": 16:9 image, lime category tag, headline, short summary. */
export function PostCard({ content }: { content: Content }) {
  return (
    <Link href={content.href ?? "#"} className="group block">
      <Thumb content={content} sizes="(min-width: 768px) 33vw, 100vw" className="aspect-video" />
      {content.category && (
        <p className="mt-4 inline-block bg-secondary-400 px-3 py-1 font-body text-xs font-bold tracking-[0.18em] text-primary-900 uppercase">{content.category.name}</p>
      )}
      <h3 className="mt-3 font-display text-xl leading-snug font-semibold text-foreground group-hover:underline">{content.title}</h3>
      {content.summary && <p className="mt-2 line-clamp-4 font-body text-sm leading-relaxed text-foreground-muted">{content.summary}</p>}
    </Link>
  );
}

export function MorePosts({ stories }: { stories: Content[] }) {
  if (stories.length === 0) return null;
  return (
    <section aria-labelledby="more-posts-title" className="mx-auto max-w-6xl px-gutter py-section-md">
      <div className="mb-6 flex items-baseline justify-between gap-4">
        <h2 id="more-posts-title" className="font-body text-sm font-medium tracking-[0.2em] text-foreground uppercase">More Posts</h2>
        <Link href="/archive" className="font-body text-sm font-medium text-secondary-400 hover:underline">All stories: newest first →</Link>
      </div>
      <div className="grid grid-cols-1 gap-x-8 gap-y-10 md:grid-cols-3">
        {stories.map((item) => (
          <PostCard key={item.id} content={item} />
        ))}
      </div>
    </section>
  );
}
