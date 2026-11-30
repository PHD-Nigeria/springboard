import { getRecentContent, getNewsBites, getPublicSiteSettings, getContentById, getActiveEdition, getHomeVideos, pickFeaturedVideo } from "@/lib/content/queries";
import { isEditorialStory } from "@/lib/content/home-helpers";
import { NewsTicker } from "@/components/home/NewsTicker";
import "@/components/home/home-theme.css";
import { LeadTile, RecentPosts, NewsBitesBanner, MorePosts } from "@/components/home/AscensionHome";
import { FeaturedVideoPanel } from "@/components/home/FeaturedVideoPanel";
import { TeamSection } from "@/components/home/TeamSection";
import { getVisibleTeamMembers } from "@/lib/content/team-queries";

export default async function Home() {
  const [recentAll, newsBites, settings, edition, allVideos, teamMembers] = await Promise.all([
    getRecentContent(30),
    getNewsBites(3),
    getPublicSiteSettings(),
    getActiveEdition(),
    getHomeVideos(),
    getVisibleTeamMembers(),
  ]);

  // Galleries and video-only items have their own slots; the story lists skip them.
  const recent = recentAll.filter(isEditorialStory);
  // The home lists are about stories, not people: birthday cards are left out of the ticker, Recent Posts and More Posts.
  const stories = recent.filter((item) => item.contentType !== "BIRTHDAY");

  // Video first: the lead video (active edition's newest, else newest overall) with every other published video selectable.
  const lead = pickFeaturedVideo(allVideos, edition?.slug ?? null);
  const videos = lead ? [lead, ...allVideos.filter((v) => v.videoId !== lead.videoId)] : [];

  // With no video the slot shows the lead story instead (the admin's pick if it is still public, else the newest).
  const pickedFeatured = !lead && settings.featuredContentId ? await getContentById(settings.featuredContentId) : null;
  const leadStory = lead ? null : (pickedFeatured ?? recent[0] ?? null);
  const pool = leadStory ? stories.filter((item) => item.id !== leadStory.id) : stories;

  // Short, fixed lists: six in the scrolling Recent Posts, then up to six cards. Nothing is repeated.
  const recentPosts = pool.slice(0, 6);
  const morePosts = pool.slice(6, 12);

  return (
    <main className="bg-background text-foreground">
      <h1 className="sr-only">{settings.siteTitle ?? "Springboard — PHD Nigeria's editorial platform"}</h1>
      <NewsTicker items={stories.slice(0, 4)} />

      {videos.length > 0 || leadStory ? (
        <section aria-label="Featured and recent" className="mx-auto max-w-6xl px-gutter pt-8 pb-section-md md:pt-10">
          <div className="grid grid-cols-1 items-start gap-8 lg:grid-cols-[minmax(0,7fr)_minmax(0,5fr)]">
            {videos.length > 0 ? <FeaturedVideoPanel videos={videos} /> : leadStory ? <LeadTile content={leadStory} /> : null}
            <RecentPosts stories={recentPosts} />
          </div>
        </section>
      ) : (
        <section className="mx-auto max-w-6xl px-gutter py-section-lg text-center">
          <p className="font-body text-sm text-foreground-muted">No published content yet.</p>
        </section>
      )}

      <NewsBitesBanner bites={newsBites} />
      <MorePosts stories={morePosts} />
      <TeamSection members={teamMembers} />
    </main>
  );
}
