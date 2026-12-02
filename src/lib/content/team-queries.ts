import { createClient } from "@/lib/supabase/server";
import { isMissingRelationError } from "@/lib/team/team";
import { getPublicUrl } from "@/lib/storage/buckets";

export interface TeamMember {
  id: string;
  name: string;
  role: string;
  displayOrder: number;
  isVisible: boolean;
  /** Media Library id of the photo, if one is chosen. */
  photoMediaId: string | null;
  /** Public URL of that photo (only PUBLIC Media Library images are ever returned), else null. */
  photoUrl: string | null;
}

/**
 * Members shown on the homepage, in the order the CMS gives them. RLS limits an anonymous visitor to visible rows,
 * and the explicit filter keeps a signed-in editor's homepage identical to a visitor's. If the team_members table
 * does not exist yet (migration not applied), the section is simply absent: the homepage never errors because of it.
 */
export async function getVisibleTeamMembers(): Promise<TeamMember[]> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("team_members")
    .select("id, name, role, display_order, is_visible, photo_media_id, team_photo:photo_media_id ( storage_path, bucket )")
    .eq("is_visible", true)
    .order("display_order", { ascending: true })
    .order("created_at", { ascending: true })
    .returns<TeamRow[]>();
  if (error) {
    if (isMissingRelationError(error)) return [];
    throw error;
  }
  return (data ?? []).map((row) => toTeamMember(supabase, row));
}

/** Every member including hidden ones, for /admin/team. Returns null when the table is missing, so the screen can explain that instead of failing. */
export async function getAllTeamMembersForAdmin(): Promise<TeamMember[] | null> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("team_members")
    .select("id, name, role, display_order, is_visible, photo_media_id, team_photo:photo_media_id ( storage_path, bucket )")
    .order("display_order", { ascending: true })
    .order("created_at", { ascending: true })
    .returns<TeamRow[]>();
  if (error) {
    if (isMissingRelationError(error)) return null;
    throw error;
  }
  return (data ?? []).map((row) => toTeamMember(supabase, row));
}

type TeamRow = {
  id: string;
  name: string;
  role: string;
  display_order: number;
  is_visible: boolean;
  photo_media_id: string | null;
  team_photo: { storage_path: string; bucket: string } | null;
};

function toTeamMember(supabase: Awaited<ReturnType<typeof createClient>>, row: TeamRow): TeamMember {
  return {
    id: row.id,
    name: row.name,
    role: row.role,
    displayOrder: row.display_order,
    isVisible: row.is_visible,
    photoMediaId: row.photo_media_id,
    photoUrl: row.team_photo && row.team_photo.bucket === "public" ? getPublicUrl(supabase, row.team_photo.storage_path) : null,
  };
}
