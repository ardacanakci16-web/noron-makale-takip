"use client";

import { createContext, useCallback, useContext, useEffect, useState } from "react";
import type { User } from "@supabase/supabase-js";
import { sb } from "@/lib/supabase";
import type { Profile, Role } from "@/lib/types";

type AuthCtx = {
  user: User | null;
  profile: Profile | null;
  roles: Role[];
  loading: boolean;
  has: (r: Role) => boolean;
  isEditor: boolean;
  refresh: () => Promise<void>;
  signOut: () => Promise<void>;
};

const Ctx = createContext<AuthCtx | null>(null);

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [user, setUser] = useState<User | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [roles, setRoles] = useState<Role[]>([]);
  const [loading, setLoading] = useState(true);

  const loadFor = useCallback(async (u: User | null) => {
    setUser(u);
    if (!u) {
      setProfile(null);
      setRoles([]);
      setLoading(false);
      return;
    }
    const [{ data: p }, { data: r }] = await Promise.all([
      sb().from("profiles").select("id,email,full_name").eq("id", u.id).maybeSingle(),
      sb().from("user_roles").select("role").eq("user_id", u.id),
    ]);
    setProfile(p ?? null);
    setRoles((r ?? []).map((x) => x.role as Role));
    setLoading(false);
  }, []);

  useEffect(() => {
    sb()
      .auth.getUser()
      .then(({ data }) => loadFor(data.user));
    const { data: sub } = sb().auth.onAuthStateChange((event, session) => {
      if (event === "SIGNED_IN" || event === "SIGNED_OUT" || event === "USER_UPDATED") {
        // Supabase callback'i içinde başka Supabase çağrısını beklememek için ertele
        setTimeout(() => loadFor(session?.user ?? null), 0);
      }
    });
    return () => sub.subscription.unsubscribe();
  }, [loadFor]);

  const has = useCallback((r: Role) => roles.includes(r), [roles]);

  const value: AuthCtx = {
    user,
    profile,
    roles,
    loading,
    has,
    isEditor: roles.includes("primary_editor") || roles.includes("secondary_editor") || roles.includes("admin"),
    refresh: async () => {
      const { data } = await sb().auth.getUser();
      await loadFor(data.user);
    },
    signOut: async () => {
      await sb().auth.signOut();
    },
  };

  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useAuth() {
  const v = useContext(Ctx);
  if (!v) throw new Error("useAuth must be used inside AuthProvider");
  return v;
}
