import {
  githubRepositoryKey,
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
