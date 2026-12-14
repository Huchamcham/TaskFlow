// Pure logic for the assistant: what the model sees, and checking what it suggests.
// Nothing here talks to the network, so it can be tested on its own.

export type Row = Record<string, unknown>;

export interface Snapshot {
  profiles: Row[];
  projects: Row[];
  project_members: Row[];
  sections: Row[];
  tasks: Row[];
  company_members?: Row[];
  companies?: Row[];
  branches?: Row[];
  departments?: Row[];
}

export type Mode = "chat" | "summarize_project" | "breakdown_task";

export interface AssistantRequest {
  mode: Mode;
  messages: { role: "user" | "assistant"; content: string }[];
  projectId?: string;
  taskId?: string;
  today: string; // YYYY-MM-DD in the person's own time zone
  /** The app can show the reply as it is written. */
  stream?: boolean;
}

export type Proposal =
  | {
    type: "create_task";
    project_id: string;
    section_id: string | null;
    title: string;
    description: string;
    assignee_id: string | null;
    due_date: string | null;
    priority: "low" | "medium" | "high";
    recurrence: string | null;
  }
  | { type: "add_subtasks"; task_id: string; titles: string[] };

const PRIORITIES = ["low", "medium", "high"];
const RECURRENCES = ["daily", "weekdays", "weekly", "monthly", "yearly"];
// Free plans cap tokens per minute, so the picture of the workspace stays compact.
const MAX_TASKS_IN_CONTEXT = 120;

const str = (value: unknown) => (typeof value === "string" ? value : "");

function nameOf(snapshot: Snapshot, id: unknown): string {
  const person = snapshot.profiles.find((p) => p.id === id);
  return str(person?.full_name).trim() || "Teammate";
}

/** The signed-in person's role in a project, including "member" through its company. */
export function roleIn(snapshot: Snapshot, projectId: string, userId: string): string | null {
  const own = snapshot.project_members.find((m) => m.project_id === projectId && m.user_id === userId);
  if (own) return str(own.role) || "member";
  const project = snapshot.projects.find((p) => p.id === projectId);
  const companyId = project?.company_id;
  if (companyId && (snapshot.company_members ?? []).some((m) => m.company_id === companyId && m.user_id === userId)) {
    return "member";
  }
  return null;
}

const canEdit = (snapshot: Snapshot, projectId: string, userId: string) =>
  ["owner", "member"].includes(roleIn(snapshot, projectId, userId) ?? "");

/** People a task in this project can be given to: editors plus company colleagues, never viewers. */
export function assignable(snapshot: Snapshot, projectId: string): Set<string> {
  const ids = new Set<string>();
  const viewers = new Set<string>();
  for (const m of snapshot.project_members) {
    if (m.project_id !== projectId) continue;
    if (m.role === "viewer") viewers.add(str(m.user_id));
    else ids.add(str(m.user_id));
  }
  const companyId = snapshot.projects.find((p) => p.id === projectId)?.company_id;
  if (companyId) {
    for (const m of snapshot.company_members ?? []) {
      if (m.company_id === companyId && !viewers.has(str(m.user_id))) ids.add(str(m.user_id));
    }
  }
  return ids;
}

function daysBetween(from: string, to: string): number {
  return Math.round((Date.parse(to) - Date.parse(from)) / 86_400_000);
}

const OTHERS_PRIVATE =
  "If the person asks what anyone else is working on, or about another person's workload, tasks, or progress, " +
  "say that only a company owner or admin can ask about a colleague's work, and do not list that person's tasks. " +
  "Questions about the person's own work, about a project, or about a single task are always fine.";

/** People whose work this person may ask about: colleagues in companies they own or administer. */
export function managedPeople(snapshot: Snapshot, userId: string): Set<string> {
  const members = snapshot.company_members ?? [];
  const runs = new Set(members
    .filter((m) => m.user_id === userId && (m.role === "owner" || m.role === "admin"))
    .map((m) => str(m.company_id)));
  return new Set(members
    .filter((m) => runs.has(str(m.company_id)) && m.user_id !== userId)
    .map((m) => str(m.user_id)));
}

/** A compact, line-based picture of the work the model may talk about. */
export function buildContext(snapshot: Snapshot, userId: string, request: AssistantRequest): string {
  const active = snapshot.projects.filter((p) =>
    !p.is_archived && (!request.projectId || p.id === request.projectId)
  );
  const activeIds = new Set(active.map((p) => p.id));
  const sectionName = (id: unknown) => str(snapshot.sections.find((s) => s.id === id)?.name);
  const projectName = (id: unknown) => str(snapshot.projects.find((p) => p.id === id)?.name);

  const relevant = snapshot.tasks.filter((t) => {
    if (!activeIds.has(t.project_id)) return false;
    if (request.taskId) return t.id === request.taskId || t.parent_task_id === request.taskId;
    if (t.status !== "done") return true;
    const completed = str(t.completed_at).slice(0, 10);
    return completed !== "" && daysBetween(completed, request.today) <= 7;
  });
  // Most urgent first, so trimming drops the least important.
  const urgency = (t: Row) => {
    if (t.status === "done") return 3;
    const due = str(t.due_date);
    if (due && due < request.today) return 0;
    if (t.assignee_id === userId) return 1;
    return 2;
  };
  relevant.sort((a, b) => urgency(a) - urgency(b) || str(a.due_date).localeCompare(str(b.due_date)));
  const shown = relevant.slice(0, MAX_TASKS_IN_CONTEXT);

  const lines: string[] = [];
  lines.push(`Today is ${request.today}. You are talking to ${nameOf(snapshot, userId)} (id ${userId}).`);
  lines.push("", "PROJECTS (id | name | your role | sections as id=name)");
  for (const p of active) {
    const sections = snapshot.sections
      .filter((s) => s.project_id === p.id)
      .sort((a, b) => Number(a.position) - Number(b.position))
      .map((s) => `${s.id}=${s.name}`)
      .join(", ");
    lines.push(`${p.id} | ${p.name} | ${roleIn(snapshot, str(p.id), userId)} | ${sections}`);
  }
  // Companies the person belongs to, and everyone they work with: colleagues in those
  // companies (even if they are on no project yet), and project members and viewers.
  const myCompanies = (snapshot.company_members ?? []).filter((m) => m.user_id === userId).map((m) => str(m.company_id));
  const companyName = (id: unknown) => str((snapshot.companies ?? []).find((c) => c.id === id)?.name) || "a company";
  const branchName = (id: unknown) => str((snapshot.branches ?? []).find((b) => b.id === id)?.name);
  const departmentName = (id: unknown) => str((snapshot.departments ?? []).find((d) => d.id === id)?.name);
  if (myCompanies.length > 0) {
    lines.push("", "COMPANIES (name | your role | branches | departments)");
    for (const companyId of myCompanies) {
      const mine = (snapshot.company_members ?? []).find((m) => m.company_id === companyId && m.user_id === userId);
      const branches = (snapshot.branches ?? []).filter((b) => b.company_id === companyId).map((b) => str(b.name));
      const departments = (snapshot.departments ?? []).filter((d) => d.company_id === companyId).map((d) => str(d.name));
      lines.push(`${companyName(companyId)} | ${str(mine?.role)} | ${branches.join(", ") || "-"} | ${departments.join(", ") || "-"}`);
    }
  }

  const people = new Set<string>([userId]);
  for (const m of snapshot.company_members ?? []) {
    if (myCompanies.includes(str(m.company_id))) people.add(str(m.user_id));
  }
  for (const p of active) for (const id of assignable(snapshot, str(p.id))) people.add(id);
  for (const m of snapshot.project_members) if (activeIds.has(m.project_id)) people.add(str(m.user_id));
  for (const t of shown) if (t.assignee_id) people.add(str(t.assignee_id));

  lines.push("", "PEOPLE (id | name | companies: role, branch, department, job title | projects they are on)");
  for (const id of people) {
    const work = (snapshot.company_members ?? [])
      .filter((m) => m.user_id === id && myCompanies.includes(str(m.company_id)))
      .map((m) => [companyName(m.company_id), str(m.role), branchName(m.branch_id), departmentName(m.department_id),
        str(m.job_title).trim()].filter(Boolean).join(", "))
      .join("; ");
    const projects = active
      .filter((p) => roleIn(snapshot, str(p.id), id) !== null)
      .map((p) => {
        const role = roleIn(snapshot, str(p.id), id);
        return role === "viewer" ? `${p.name} (viewer)` : str(p.name);
      })
      .join(", ");
    lines.push(`${id} | ${nameOf(snapshot, id)}${id === userId ? " (you)" : ""} | ${work || "-"} | ${projects || "none"}`);
  }

  // Only company owners and admins may ask what a colleague is working on, and only about
  // people in the companies they run. Everyone can ask about their own work.
  const managed = managedPeople(snapshot, userId);
  lines.push("", "ASKING ABOUT SOMEONE'S WORK");
  if (managed.size > 0) {
    const names = [...managed].map((id) => nameOf(snapshot, id)).join(", ");
    lines.push(`As a company owner or admin, the person may ask what these colleagues are working on: ${names}.`);
    lines.push(OTHERS_PRIVATE);
    lines.push("", "WORKLOAD (person | open tasks | overdue | open tasks as title (project, due date))");
    for (const id of managed) {
      const open = snapshot.tasks.filter((t) =>
        t.assignee_id === id && t.status !== "done" &&
        !snapshot.projects.find((p) => p.id === t.project_id)?.is_archived
      ).sort((a, b) => (str(a.due_date) || "9999").localeCompare(str(b.due_date) || "9999"));
      const overdue = open.filter((t) => str(t.due_date) !== "" && str(t.due_date) < request.today).length;
      const listed = open.slice(0, 8)
        .map((t) => `${str(t.title).replaceAll("|", "/")} (${projectName(t.project_id)}, ${str(t.due_date) || "no due date"})`)
        .join("; ");
      lines.push(`${nameOf(snapshot, id)} | ${open.length} | ${overdue} | ${listed || "nothing open"}${
        open.length > 8 ? `; and ${open.length - 8} more` : ""
      }`);
    }
  } else {
    lines.push(`The person is not a company owner or admin. ${OTHERS_PRIVATE}`);
  }

  lines.push("", "TASKS (id | project | section | title | status | assignee | due | priority | parent)");
  for (const t of shown) {
    lines.push([
      t.id,
      projectName(t.project_id),
      sectionName(t.section_id) || "-",
      str(t.title).replaceAll("|", "/"),
      t.status,
      t.assignee_id ? nameOf(snapshot, t.assignee_id) : "unassigned",
      t.due_date ?? "-",
      t.priority,
      t.parent_task_id ?? "-",
    ].join(" | "));
    const description = str(t.description).trim();
    if (description && request.mode !== "chat") lines.push(`  description: ${description.slice(0, 400)}`);
  }
  if (relevant.length > shown.length) {
    lines.push(`(${relevant.length - shown.length} more tasks not shown)`);
  }
  return lines.join("\n");
}

const RULES = `You are the assistant inside TaskFlow, a task manager for small teams.
Answer only from the workspace data below. If something is not in the data, say you can't see it.
Be brief and practical: short sentences, at most 8 bullet points, no markdown headings.
Refer to tasks and people by name, never by id.
Match names loosely: ignore capital letters, and treat a first name or a close spelling as that person.
PEOPLE lists everyone the person works with, including colleagues who are on no project yet.

You can suggest changes. The person reviews each one and taps to apply it; you never change anything yourself.
Only suggest changes when the person asks for them, or when the mode below calls for them.

Reply with ONE JSON object and nothing else:
{"reply": "<what to show the person>", "proposals": [ ... ]}
Each proposal is one of:
{"type": "create_task", "project_id": "<id>", "section_id": "<id or null>", "title": "<short>",
 "description": "<optional>", "assignee_id": "<person id or null>", "due_date": "<YYYY-MM-DD or null>",
 "priority": "low|medium|high", "recurrence": "daily|weekdays|weekly|monthly|yearly or null"}
{"type": "add_subtasks", "task_id": "<id>", "titles": ["<short step>", ...]}
Use only ids that appear in the data. Use "proposals": [] when there is nothing to suggest.`;

const MODE_NOTES: Record<Mode, string> = {
  chat: "MODE: chat. Answer the person's latest message.",
  summarize_project:
    "MODE: summarise this project. Say what was finished in the last 7 days, what is in progress, what is overdue or blocked, and what needs attention next. Do not suggest changes.",
  breakdown_task:
    "MODE: break the task with the given id into 3 to 7 concrete subtasks, in order. Return them as one add_subtasks proposal, and keep the reply to one sentence. Skip steps that already exist as subtasks.",
};

export function buildMessages(snapshot: Snapshot, userId: string, request: AssistantRequest) {
  const focus = request.taskId ? `\nThe task in question has id ${request.taskId}.` : "";
  const system = `${RULES}\n\n${MODE_NOTES[request.mode]}${focus}\n\nWORKSPACE DATA\n${
    buildContext(snapshot, userId, request)
  }`;
  const history = request.messages
    .filter((m) => (m.role === "user" || m.role === "assistant") && typeof m.content === "string")
    .slice(-10)
    .map((m) => ({ role: m.role, content: m.content.slice(0, 2000) }));
  if (history.length === 0) {
    history.push({
      role: "user",
      content: request.mode === "summarize_project" ? "Summarise this project." : "Suggest subtasks for this task.",
    });
  }
  return [{ role: "system", content: system }, ...history];
}

/** Reads the model's answer, tolerating stray text around the JSON. */
export function parseOutput(content: string): { reply: string; proposals: unknown[] } {
  const attempts = [content.trim()];
  const fenced = content.match(/```(?:json)?\s*([\s\S]*?)```/);
  if (fenced) attempts.push(fenced[1].trim());
  const first = content.indexOf("{"), last = content.lastIndexOf("}");
  if (first >= 0 && last > first) attempts.push(content.slice(first, last + 1));
  for (const text of attempts) {
    try {
      const value = JSON.parse(text);
      if (value && typeof value === "object" && typeof value.reply === "string") {
        return { reply: value.reply.trim(), proposals: Array.isArray(value.proposals) ? value.proposals : [] };
      }
    } catch {
      // Try the next reading.
    }
  }
  return { reply: content.trim(), proposals: [] };
}

const cleanTitle = (value: unknown) => str(value).replace(/\s+/g, " ").trim().slice(0, 200);
const isDate = (value: unknown) => typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
  !Number.isNaN(Date.parse(value));

/** Keeps only suggestions the person could make themselves, with ids that really exist. */
export function validateProposals(raw: unknown[], snapshot: Snapshot, userId: string): Proposal[] {
  const result: Proposal[] = [];
  for (const item of raw.slice(0, 10)) {
    if (!item || typeof item !== "object") continue;
    const p = item as Row;
    if (p.type === "create_task") {
      const projectId = str(p.project_id);
      const title = cleanTitle(p.title);
      if (!title || !snapshot.projects.some((x) => x.id === projectId && !x.is_archived)) continue;
      if (!canEdit(snapshot, projectId, userId)) continue;
      const sectionId = snapshot.sections.some((s) => s.id === p.section_id && s.project_id === projectId)
        ? str(p.section_id)
        : null;
      const assignee = str(p.assignee_id);
      result.push({
        type: "create_task",
        project_id: projectId,
        section_id: sectionId,
        title,
        description: str(p.description).trim().slice(0, 2000),
        assignee_id: assignable(snapshot, projectId).has(assignee) ? assignee : null,
        due_date: isDate(p.due_date) ? str(p.due_date) : null,
        priority: PRIORITIES.includes(str(p.priority)) ? str(p.priority) as "low" | "medium" | "high" : "medium",
        recurrence: RECURRENCES.includes(str(p.recurrence)) ? str(p.recurrence) : null,
      });
    } else if (p.type === "add_subtasks") {
      const task = snapshot.tasks.find((t) => t.id === p.task_id);
      if (!task || task.parent_task_id || !canEdit(snapshot, str(task.project_id), userId)) continue;
      const existing = new Set(
        snapshot.tasks.filter((t) => t.parent_task_id === task.id).map((t) => str(t.title).toLowerCase()),
      );
      const titles = (Array.isArray(p.titles) ? p.titles : [])
        .map(cleanTitle)
        .filter((title, index, all) => title && !existing.has(title.toLowerCase()) && all.indexOf(title) === index)
        .slice(0, 10);
      if (titles.length > 0) result.push({ type: "add_subtasks", task_id: str(task.id), titles });
    }
  }
  return result;
}

export function readRequest(body: unknown): AssistantRequest | null {
  if (!body || typeof body !== "object") return null;
  const b = body as Row;
  const mode = b.mode as Mode;
  if (!["chat", "summarize_project", "breakdown_task"].includes(mode)) return null;
  if (!isDate(b.today)) return null;
  if (mode === "summarize_project" && typeof b.projectId !== "string") return null;
  if (mode === "breakdown_task" && typeof b.taskId !== "string") return null;
  const messages = Array.isArray(b.messages) ? b.messages as AssistantRequest["messages"] : [];
  if (mode === "chat" && !messages.some((m) => m?.role === "user" && str(m.content).trim())) return null;
  return {
    mode,
    messages,
    projectId: typeof b.projectId === "string" ? b.projectId : undefined,
    taskId: typeof b.taskId === "string" ? b.taskId : undefined,
    today: str(b.today),
    stream: b.stream === true,
  };
}

/**
 * Pulls the "reply" text out of the model's JSON answer while it is still arriving, so it
 * can be shown as it is written. Feed it each new piece; it returns the newly readable text.
 */
export class ReplyExtractor {
  private buffer = "";
  private position = -1;
  private finished = false;

  private plain = false;

  feed(piece: string): string {
    this.buffer += piece;
    if (this.finished) return "";
    // A model that answers in plain text instead of JSON: the whole answer is the reply.
    if (!this.plain && this.position < 0) {
      const start = this.buffer.trimStart();
      if (start.length > 0 && !start.startsWith("{") && !start.startsWith("`")) {
        this.plain = true;
        return this.buffer;
      }
    }
    if (this.plain) return piece;
    if (this.position < 0) {
      const start = /"reply"\s*:\s*"/.exec(this.buffer);
      if (!start) return "";
      this.position = start.index + start[0].length;
    }
    let text = "";
    let i = this.position;
    while (i < this.buffer.length) {
      const char = this.buffer[i];
      if (char === '"') {
        this.finished = true;
        i++;
        break;
      }
      if (char === "\\") {
        if (i + 1 >= this.buffer.length) break;
        const escaped = this.buffer[i + 1];
        if (escaped === "u") {
          if (i + 6 > this.buffer.length) break;
          text += String.fromCharCode(parseInt(this.buffer.slice(i + 2, i + 6), 16));
          i += 6;
          continue;
        }
        text += ({ n: "\n", t: "\t", r: "\r", b: "\b", f: "\f" } as Record<string, string>)[escaped] ?? escaped;
        i += 2;
        continue;
      }
      text += char;
      i++;
    }
    this.position = i;
    return text;
  }
}
