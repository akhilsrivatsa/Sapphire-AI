import {
  githubRepositoryKey,
  repositoryPermissionAllowsRead,
  selectUninstalledPublicRepositories,
} from './github_workspace.ts';

Deno.test('keeps public collaborator repositories and removes private or installed duplicates', () => {
  const repositories = [
    { name: 'shared', private: false, owner: { login: 'Acme' } },
    { name: 'private', private: true, owner: { login: 'Acme' } },
    { name: 'installed', private: false, owner: { login: 'Bharath' } },
  ];
  const installed = new Set(['bharath/installed']);

  const selected = selectUninstalledPublicRepositories(
    repositories,
    installed,
  );

  if (
    selected.length != 1 || githubRepositoryKey(selected[0]) != 'acme/shared'
  ) {
    throw new Error(
      `Unexpected repository selection: ${JSON.stringify(selected)}`,
    );
  }
});

Deno.test('accepts readable collaborator roles and rejects absent access', () => {
  for (const permission of ['read', 'triage', 'write', 'maintain', 'admin']) {
    if (!repositoryPermissionAllowsRead(permission)) {
      throw new Error(`Expected ${permission} to allow repository reads.`);
    }
  }
  for (const permission of [undefined, null, '', 'none']) {
    if (repositoryPermissionAllowsRead(permission)) {
      throw new Error(`Expected ${permission} to deny repository reads.`);
    }
  }
});
