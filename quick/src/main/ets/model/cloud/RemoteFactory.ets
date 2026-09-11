// 依据云同步设置构造对应的远端通道实例。
import { RemoteFs } from './RemoteFs';
import { WebdavRemote } from './WebdavRemote';
import { S3Remote } from './S3Remote';
import { createGithubGistRemote, createGiteeGistRemote } from './GistRemote';
import {
  CloudSyncSettings, PROVIDER_S3, PROVIDER_GITHUB_GIST, PROVIDER_GITEE_SNIPPET,
} from './CloudTypes';

export function createRemote(settings: CloudSyncSettings): RemoteFs {
  if (settings.provider === PROVIDER_S3) {
    return new S3Remote(settings.s3, settings.remoteRoot);
  }
  if (settings.provider === PROVIDER_GITHUB_GIST) {
    return createGithubGistRemote(settings.github.gistId, settings.github.accessToken);
  }
  if (settings.provider === PROVIDER_GITEE_SNIPPET) {
    return createGiteeGistRemote(settings.gitee.apiEndpoint, settings.gitee.gistId, settings.gitee.accessToken);
  }
  return new WebdavRemote(settings.webdav, settings.remoteRoot);
}
