export type Role = "admin" | "researcher" | "primary_editor" | "secondary_editor" | "reviewer";

export type Status =
  | "draft"
  | "editor1_review"
  | "editor2_review"
  | "editor_revision"
  | "reviewer_assignment"
  | "under_review"
  | "reviewer_revision"
  | "submit_window"
  | "submit_expired"
  | "submit_declared"
  | "submitted"
  | "journal_revision"
  | "journal_revision_done"
  | "journal_rejected"
  | "rework"
  | "accepted"
  | "archived";

export type Profile = { id: string; email: string; full_name: string };

export type Article = {
  id: string;
  doc_code?: string | null;
  title: string;
  abstract: string;
  owner_id: string;
  status: Status;
  round: number;
  review_days: number;
  review_deadline: string | null;
  submit_deadline: string | null;
  journal_name: string | null;
  journal_publisher: string | null;
  journal_quartile: string | null;
  journal_indexes: string | null;
  journal_url: string | null;
  journal_deadline: string | null;
  created_at: string;
  updated_at: string;
};

export type ArticleAuthor = { article_id: string; position: number; user_id: string | null; name: string };

export type ArticleFile = {
  id: string;
  article_id: string;
  kind: "manuscript" | "editor_note" | "reviewer_file" | "journal_file" | "journal_template" | "response";
  path: string;
  file_name: string;
  uploaded_by: string;
  version?: number;
  created_at: string;
};

export type ArticleEvent = {
  id: number;
  article_id: string;
  actor_id: string | null;
  action: string;
  note: string | null;
  created_at: string;
};

export type Assignment = {
  article_id?: string;
  reviewer_id: string | null;
  reviewer_label?: string;
  decision: "approve" | "revision" | null;
  note: string | null;
  decided_at: string | null;
};

export type UploadChecklistRecord = {
  id: number;
  article_id: string;
  user_id: string;
  status: Status;
  items: string[];
  created_at: string;
};

export type SubmissionChecklistRecord = {
  id: number;
  article_id: string;
  user_id: string;
  items: Record<string, boolean>;
  journal_name: string | null;
  created_at: string;
};

export type AuditLog = {
  id: number;
  actor_id: string | null;
  actor_email: string | null;
  entity_type: string;
  entity_id: string | null;
  action: string;
  summary: string;
  details: Record<string, unknown> | null;
  created_at: string;
};

export type Notification = {
  id: number;
  article_id: string | null;
  message: string;
  is_read: boolean;
  created_at: string;
};

export type ArticleData = {
  article: Article;
  authors: ArticleAuthor[];
  files: ArticleFile[];
  events: ArticleEvent[];
  assignments: Assignment[];
  people: Map<string, Profile>;
};

export type Researcher = {
  id: string;
  full_name: string;
  orcid: string | null;
  email: string | null;
  institution: string | null;
};

export type Publication = {
  id: string;
  article_id: string | null;
  title: string;
  sent_date: string | null;
  journal: string | null;
  author_name: string | null;
  status: string;
  note: string | null;
  quartile: string | null;
  indexes: string | null;
};
