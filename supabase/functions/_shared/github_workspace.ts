export type GitHubRepositoryIdentity = {
  name: string;
  private: boolean;
  owner: { login: string };
};

export function githubRepositoryKey(
  repository: GitHubRepositoryIdentity,
): string {
  return `${repository.owner.login}/${repository.name}`.toLowerCase();
}

export function selectUninstalledPublicRepositories<
  T extends GitHubRepositoryIdentity,
>(repositories: T[], installedRepositoryKeys: Set<string>): T[] {
  return repositories.filter(
    (repository) =>
      !repository.private &&
      !installedRepositoryKeys.has(githubRepositoryKey(repository)),
  );
}

const readablePermissions = new Set([
  'pull',
  'read',
  'triage',
  'push',
  'write',
  'maintain',
  'admin',
]);

export function repositoryPermissionAllowsRead(
  permission: string | null | undefined,
): boolean {
  return permission != null && readablePermissions.has(permission);
}
