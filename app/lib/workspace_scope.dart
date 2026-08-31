enum WorkspaceScope { repository, owner, all }

WorkspaceScope workspaceScopeFromQuery(String? value) => switch (value) {
  'owner' => WorkspaceScope.owner,
  'all' => WorkspaceScope.all,
  _ => WorkspaceScope.repository,
};
