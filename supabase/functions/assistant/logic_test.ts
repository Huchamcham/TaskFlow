import { deepStrictEqual as assertEquals, ok as assert } from "node:assert";
import {
  buildContext, buildMessages, parseOutput, readRequest, ReplyExtractor, type Snapshot, validateProposals,
} from "./logic.ts";

const me = "u-me", sam = "u-sam", viewer = "u-view", outsider = "u-out";

const snapshot: Snapshot = {
  profiles: [
    { id: me, full_name: "Houssam" },
    { id: sam, full_name: "Sam Lee" },
    { id: viewer, full_name: "Rania" },
    { id: outsider, full_name: "Stranger" },
  ],
  projects: [
    { id: "p1", name: "Launch", is_archived: false, company_id: "c1" },
    { id: "p2", name: "Read only", is_archived: false, company_id: null },
    { id: "p3", name: "Old", is_archived: true, company_id: null },
  ],
  project_members: [
    { project_id: "p1", user_id: me, role: "owner" },
    { project_id: "p1", user_id: viewer, role: "viewer" },
    { project_id: "p2", user_id: me, role: "viewer" },
    { project_id: "p3", user_id: me, role: "owner" },
  ],
  company_members: [
    { company_id: "c1", user_id: me },
    { company_id: "c1", user_id: sam },
  ],
  sections: [
    { id: "s1", project_id: "p1", name: "To Do", position: 1000 },
    { id: "s2", project_id: "p1", name: "Done", position: 2000 },
  ],
  tasks: [
    { id: "t1", project_id: "p1", section_id: "s1", title: "Write | announcement", status: "todo",
      assignee_id: me, due_date: "2026-12-01", priority: "high", parent_task_id: null },
    { id: "t2", project_id: "p1", section_id: null, title: "Outline", status: "todo",
      assignee_id: null, due_date: null, priority: "low", parent_task_id: "t1" },
    { id: "t3", project_id: "p1", section_id: "s2", title: "Old win", status: "done",
      completed_at: "2026-11-01T10:00:00Z", priority: "low", parent_task_id: null },
    { id: "t4", project_id: "p2", section_id: null, title: "Look only", status: "todo",
      priority: "low", parent_task_id: null },
  ],
};

const request = { mode: "chat" as const, messages: [{ role: "user" as const, content: "Hi" }], today: "2026-12-09" };

Deno.test("context covers active work and leaves out old or archived items", () => {
  const context = buildContext(snapshot, me, request);
  assert(context.includes("Today is 2026-12-09"));
  assert(context.includes("Write / announcement"), "pipes in titles are escaped");
  assert(context.includes("Sam Lee"), "company colleagues can be assigned, so they are listed");
  assert(!context.includes("Old win"), "work finished over a week ago is left out");
  assert(!context.includes("| Old |"), "archived projects are left out");
});

Deno.test("every colleague is listed with where they work, even with no projects", () => {
  const withCompany: Snapshot = {
    ...snapshot,
    profiles: [...snapshot.profiles, { id: "u-datti", full_name: "Datti" }],
    companies: [{ id: "c1", name: "Jojo" }, { id: "c9", name: "Elsewhere" }],
    branches: [{ id: "b1", company_id: "c1", name: "Riyadh" }],
    departments: [{ id: "d1", company_id: "c1", name: "Design" }],
    company_members: [
      { company_id: "c1", user_id: me, role: "owner" },
      { company_id: "c1", user_id: sam, role: "member" },
      { company_id: "c1", user_id: "u-datti", role: "admin", branch_id: "b1", department_id: "d1", job_title: "Designer" },
      { company_id: "c9", user_id: outsider, role: "member" },
    ],
    // Datti's company has no projects, so the old context left Datti out.
    projects: snapshot.projects.map((p) => ({ ...p, company_id: null })),
  };
  const context = buildContext(withCompany, me, request);
  assert(context.includes("u-datti | Datti | Jojo, admin, Riyadh, Design, Designer | none"), context);
  assert(context.includes("Jojo | owner | Riyadh | Design"), "companies are described");
  assert(context.includes("Rania | - | Launch (viewer)"), "project viewers are listed as viewers");
  assert(!context.includes("Stranger"), "people in other companies stay private");
  assert(context.includes("Houssam (you)"));
});

Deno.test("only company owners and admins get colleagues' workloads", () => {
  const team: Snapshot = {
    ...snapshot,
    profiles: [...snapshot.profiles, { id: "u-datti", full_name: "Datti" }],
    companies: [{ id: "c1", name: "Jojo" }],
    company_members: [
      { company_id: "c1", user_id: me, role: "owner" },
      { company_id: "c1", user_id: sam, role: "member" },
      { company_id: "c1", user_id: "u-datti", role: "admin" },
    ],
    tasks: [
      ...snapshot.tasks,
      { id: "t9", project_id: "p1", section_id: "s1", title: "Draw the logo", status: "in_progress",
        assignee_id: "u-datti", due_date: "2026-12-05", priority: "high", parent_task_id: null },
    ],
  };
  const owner = buildContext(team, me, request);
  assert(owner.includes("may ask what these colleagues are working on: Sam Lee, Datti"), owner);
  assert(owner.includes("Datti | 1 | 1 | Draw the logo (Launch, 2026-12-05)"), "workload with overdue count");

  const admin = buildContext(team, "u-datti", request);
  assert(admin.includes("WORKLOAD"), "admins see workloads too");

  const member = buildContext(team, sam, request);
  assert(member.includes("The person is not a company owner or admin."), member);
  assert(member.includes("only a company owner or admin can ask about a colleague's work"));
  assert(!member.includes("WORKLOAD"), "members get no workload summary");
});

Deno.test("only valid suggestions the person could make themselves survive", () => {
  const proposals = validateProposals([
    { type: "create_task", project_id: "p1", section_id: "s1", title: "  Book   venue ", assignee_id: sam,
      due_date: "2026-12-12", priority: "high", recurrence: "weekly" },
    { type: "create_task", project_id: "p1", title: "Give to viewer", assignee_id: viewer, priority: "urgent",
      due_date: "next week" },
    { type: "create_task", project_id: "p2", title: "Viewer cannot add" },
    { type: "create_task", project_id: "p3", title: "Archived" },
    { type: "create_task", project_id: "nope", title: "Made-up project" },
    { type: "add_subtasks", task_id: "t1", titles: ["Outline", "Draft", "Draft", "", "Proofread"] },
    { type: "add_subtasks", task_id: "t2", titles: ["Subtask of a subtask"] },
    { type: "delete_everything" },
  ], snapshot, me);

  assertEquals(proposals.length, 3);
  assertEquals(proposals[0], {
    type: "create_task", project_id: "p1", section_id: "s1", title: "Book venue", description: "",
    assignee_id: sam, due_date: "2026-12-12", priority: "high", recurrence: "weekly",
  });
  assertEquals(proposals[1], {
    type: "create_task", project_id: "p1", section_id: null, title: "Give to viewer", description: "",
    assignee_id: null, due_date: null, priority: "medium", recurrence: null,
  }, "viewers, bad priorities, and bad dates are cleared");
  assertEquals(proposals[2], { type: "add_subtasks", task_id: "t1", titles: ["Draft", "Proofread"] },
    "existing and repeated subtasks are skipped");
});

Deno.test("the model's answer is read even with stray text around it", () => {
  assertEquals(parseOutput('{"reply":"Hi","proposals":[]}'), { reply: "Hi", proposals: [] });
  assertEquals(parseOutput('Sure!\n```json\n{"reply":"Done","proposals":[{"type":"x"}]}\n```'),
    { reply: "Done", proposals: [{ type: "x" }] });
  assertEquals(parseOutput("Just plain words."), { reply: "Just plain words.", proposals: [] });
});

Deno.test("requests are checked before anything is spent", () => {
  assertEquals(readRequest(null), null);
  assertEquals(readRequest({ mode: "chat", messages: [], today: "2026-12-09" }), null);
  assertEquals(readRequest({ mode: "breakdown_task", today: "2026-12-09" }), null);
  assertEquals(readRequest({ mode: "hack", today: "2026-12-09" }), null);
  assert(readRequest({ mode: "summarize_project", projectId: "p1", today: "2026-12-09" }));
});

Deno.test("conversation history is capped and a default question is added", () => {
  const long = Array.from({ length: 30 }, (_, i) => ({ role: "user" as const, content: `message ${i}` }));
  const messages = buildMessages(snapshot, me, { ...request, messages: long });
  assertEquals(messages.length, 11, "system prompt plus the last 10 messages");
  const breakdown = buildMessages(snapshot, me, { mode: "breakdown_task", messages: [], taskId: "t1", today: "2026-12-09" });
  assertEquals(breakdown.at(-1)?.content, "Suggest subtasks for this task.");
});

Deno.test("the reply is read out of the JSON answer while it streams in", () => {
  const answer = '{"reply": "Line one\\nSays \\"hi\\" \\u00e9t\\u00e9.", "proposals": [{"type":"x"}]}';
  // Split everywhere, including in the middle of escapes.
  for (const size of [1, 2, 3, 7, answer.length]) {
    const extractor = new ReplyExtractor();
    let text = "";
    for (let i = 0; i < answer.length; i += size) text += extractor.feed(answer.slice(i, i + size));
    assertEquals(text, 'Line one\nSays "hi" été.');
  }
  assertEquals(new ReplyExtractor().feed('{"proposals": []}'), "", "no reply yet means nothing to show");

  const plain = new ReplyExtractor();
  assertEquals(plain.feed("  Two tasks"), "  Two tasks", "plain-text answers show as they are written");
  assertEquals(plain.feed(" are overdue."), " are overdue.");

  const fenced = new ReplyExtractor();
  assertEquals(fenced.feed('```json\n{"reply": "Fenced'), "Fenced", "answers wrapped in a code block still stream");
});

Deno.test("streaming requests are recognised", () => {
  assertEquals(readRequest({ ...request, stream: true })?.stream, true);
  assertEquals(readRequest(request)?.stream, false);
});
