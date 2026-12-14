import '../../features/auth/auth_repository.dart';
import 'workspace.dart';

Json demoSeed(DateTime now) {
  final day = calendarDay(now);
  String due(int offset) => dateKey(DateTime(day.year, day.month, day.day + offset));
  String ago(int days) => now.subtract(Duration(days: days)).toUtc().toIso8601String();

  final projects = [
    ('launch', 'Product launch', 'Coordinate the announcement, creative assets, and release checklist.'),
    ('site', 'Website refresh', 'Improve the onboarding pages and publish the new design.'),
    ('welcome', 'Client onboarding', 'Give new clients a clear first-week plan.'),
  ];
  const sectionNames = ['To Do', 'In Progress', 'Done'];

  Json task(String id, String project, int column, String title, {
    String? parent,
    String? assignee,
    int? days,
    String description = '',
    String priority = 'medium',
    String status = 'todo',
    int position = 1000,
    String? recurrence,
    String? assignedBy,
    bool requiresSubmission = false,
  }) => {
    'id': id,
    'project_id': project,
    'section_id': parent == null ? '$project-$column' : null,
    'parent_task_id': parent,
    'title': title,
    'description': description,
    'assignee_id': assignee,
    'due_date': days == null ? null : due(days),
    'priority': priority,
    'status': status,
    'position': position,
    'completed_at': status == 'done' ? ago(1) : null,
    'recurrence': recurrence,
    'assigned_by': assignee == null ? null : assignedBy ?? assignee,
    'requires_submission': requiresSubmission,
  };

  return {
    'profiles': [
      {'id': demoUserId, 'full_name': 'Alex Rivera', 'demo_email': 'alex@taskflow.example'},
      {'id': 'demo-sam', 'full_name': 'Sam Lee', 'demo_email': 'sam@taskflow.example'},
      {'id': 'demo-jules', 'full_name': 'Jules Park', 'demo_email': 'jules@taskflow.example'},
      {'id': 'demo-rania', 'full_name': 'Rania Haddad', 'demo_email': 'rania@taskflow.example'},
    ],
    'projects': [
      for (final (index, (id, name, description)) in projects.indexed)
        {
          'id': id, 'name': name, 'description': description,
          'owner_id': demoUserId, 'is_archived': false, 'created_at': ago(index),
          'company_id': id == 'launch' ? 'northwind' : null,
          'branch_id': id == 'launch' ? 'riyadh' : null,
          'department_id': id == 'launch' ? 'marketing' : null,
          // One project due soon, one already past its date.
          'due_date': switch (id) { 'launch' => due(12), 'site' => due(-2), _ => null },
        },
    ],
    'project_members': [
      for (final (id, _, _) in projects)
        {'project_id': id, 'user_id': demoUserId, 'role': 'owner'},
      {'project_id': 'launch', 'user_id': 'demo-sam', 'role': 'member'},
      {'project_id': 'launch', 'user_id': 'demo-jules', 'role': 'member'},
      {'project_id': 'launch', 'user_id': 'demo-rania', 'role': 'viewer'},
      {'project_id': 'site', 'user_id': 'demo-jules', 'role': 'member'},
    ],
    'sections': [
      for (final (id, _, _) in projects)
        for (final (index, name) in sectionNames.indexed)
          {'id': '$id-$index', 'project_id': id, 'name': name, 'position': (index + 1) * 1000},
    ],
    'tasks': [
      task('announce', 'launch', 0, 'Draft launch announcement', assignee: demoUserId, days: 0, priority: 'high',
        assignedBy: 'demo-sam', requiresSubmission: true,
        description: 'Write a short email and an in-app announcement. Share the draft with the team before publishing.'),
      task('schedule', 'launch', 0, 'Schedule the release posts', assignee: 'demo-sam', days: 3, position: 2000),
      task('visuals', 'launch', 1, 'Review the launch visuals', assignee: 'demo-jules', days: 1, status: 'in_review',
        assignedBy: demoUserId),
      task('brief', 'launch', 2, 'Approve the launch brief', assignee: demoUserId, status: 'done'),
      task('email', 'launch', 0, 'Outline the email', parent: 'announce', status: 'done'),
      task('app-copy', 'launch', 0, 'Draft the in-app message', parent: 'announce', position: 2000),
      task('access', 'site', 1, 'Check form accessibility', assignee: demoUserId, days: -1, priority: 'high', status: 'in_progress'),
      task('assets', 'site', 0, 'Export the new illustrations', assignee: 'demo-jules', days: 5, priority: 'low'),
      task('handbook', 'welcome', 0, 'Update the welcome guide', assignee: demoUserId, days: 7),
      task('checklist', 'welcome', 2, 'Agree on the intake checklist', status: 'done'),
      task('client-update', 'welcome', 0, 'Send the weekly client update', assignee: demoUserId, days: 2,
        position: 2000, recurrence: 'weekly'),
    ],
    'comments': [
      {
        'id': 'demo-comment', 'task_id': 'announce', 'author_id': 'demo-sam',
        'body': 'I added the release date to the brief. Let me know when the draft is ready for review.',
        'mention_ids': [demoUserId],
        'created_at': ago(1),
      },
    ],
    'project_invites': [],
    'task_files': [
      {'id': 'file-brief', 'project_id': 'launch', 'task_id': 'announce', 'kind': 'brief',
        'name': 'launch-brief.pdf', 'path': 'demo/launch-brief.pdf', 'size_bytes': 248000,
        'mime_type': 'application/pdf', 'uploaded_by': 'demo-sam', 'created_at': ago(2)},
      {'id': 'file-visuals', 'project_id': 'launch', 'task_id': 'visuals', 'kind': 'submission',
        'name': 'launch-visuals.zip', 'path': 'demo/launch-visuals.zip', 'size_bytes': 5800000,
        'mime_type': 'application/zip', 'uploaded_by': 'demo-jules', 'created_at': ago(1)},
    ],
    'labels': [
      {'id': 'label-urgent', 'project_id': 'launch', 'name': 'Urgent', 'color': 'red'},
      {'id': 'label-design', 'project_id': 'launch', 'name': 'Design', 'color': 'purple'},
      {'id': 'label-copy', 'project_id': 'launch', 'name': 'Copywriting', 'color': 'teal'},
      {'id': 'label-a11y', 'project_id': 'site', 'name': 'Accessibility', 'color': 'green'},
    ],
    'task_labels': [
      {'project_id': 'launch', 'task_id': 'announce', 'label_id': 'label-copy'},
      {'project_id': 'launch', 'task_id': 'announce', 'label_id': 'label-urgent'},
      {'project_id': 'launch', 'task_id': 'visuals', 'label_id': 'label-design'},
      {'project_id': 'site', 'task_id': 'access', 'label_id': 'label-a11y'},
    ],
    'companies': [
      {'id': 'northwind', 'name': 'Northwind Trading', 'owner_id': demoUserId, 'created_at': ago(30)},
    ],
    'branches': [
      {'id': 'riyadh', 'company_id': 'northwind', 'name': 'Riyadh', 'location': 'Saudi Arabia'},
      {'id': 'kl', 'company_id': 'northwind', 'name': 'Kuala Lumpur', 'location': 'Malaysia'},
    ],
    'departments': [
      {'id': 'marketing', 'company_id': 'northwind', 'name': 'Marketing'},
      {'id': 'design', 'company_id': 'northwind', 'name': 'Design'},
    ],
    'company_members': [
      {'company_id': 'northwind', 'user_id': demoUserId, 'role': 'owner',
        'branch_id': 'riyadh', 'department_id': 'marketing', 'job_title': 'Product manager'},
      {'company_id': 'northwind', 'user_id': 'demo-sam', 'role': 'admin',
        'branch_id': 'kl', 'department_id': 'design', 'job_title': 'Designer'},
    ],
    'company_invites': [],
    'company_invite_links': [
      {'id': 'demo-link', 'company_id': 'northwind', 'code': 'NWT-WELCOME', 'role': 'member',
        'expires_at': null, 'uses': 1},
    ],
  };
}
