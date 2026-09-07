export const add: (a: number, b: number) => number;
export const version: () => string;
export const strLen: (s: string) => number;

export const enum MeatEvent {
  CONNECTED = 1,
  OUTPUT = 2,
  ERROR = 3,
  DISCONNECTED = 4,
  SCREEN = 5,
  MONITOR = 6,
  SFTP_LIST = 7,
  SFTP_TEXT = 8,
  SFTP_DONE = 9,
  SFTP_FILE = 10,
}

export type MeatEventCallback = (sessionId: number, type: number, data: Uint8Array) => void;

export const setEventCallback: (cb: MeatEventCallback) => void;
export const createSession: (sessionId: number, host: string, port: number, user: string, password: string, keyPath: string, keyPassphrase: string) => number;
export const writeInput: (sessionId: number, data: Uint8Array) => number;
export const resizeTerminal: (sessionId: number, cols: number, rows: number) => number;
export const viewTerminal: (sessionId: number, offset: number) => number;
export const termSearch: (sessionId: number, keyword: string) => number;
export const disconnect: (sessionId: number) => number;
export const monitorQuery: (sessionId: number) => number;
export const sysinfoQuery: (sessionId: number) => number;
export const procQuery: (sessionId: number) => number;
export const probeHosts: (list: string) => void;

// SFTP
export const sftpList: (sessionId: number, path: string) => number;
export const sftpMkdir: (sessionId: number, path: string) => number;
export const sftpRm: (sessionId: number, path: string, isDir: number) => number;
export const sftpRename: (sessionId: number, from: string, to: string) => number;
export const sftpReadText: (sessionId: number, path: string) => number;
export const sftpDownload: (sessionId: number, path: string) => number;
export const sftpDownloadCancel: (sessionId: number) => number;
export const sftpWriteText: (sessionId: number, path: string, content: string) => number;
export const sftpUploadBegin: (sessionId: number, remotePath: string) => number;
export const sftpUploadChunk: (sessionId: number, data: Uint8Array) => number;
export const sftpUploadEnd: (sessionId: number) => number;
export const sftpUploadCancel: (sessionId: number) => number;
export const sftpClose: (sessionId: number) => number;

// 隧道（端口转发）
export const tunnelStart: (sessionId: number, rules: string) => number;
export const tunnelStop: (sessionId: number) => number;
