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
}

export type MeatEventCallback = (sessionId: number, type: number, data: Uint8Array) => void;

export const setEventCallback: (cb: MeatEventCallback) => void;
export const createSession: (sessionId: number, host: string, port: number, user: string, password: string) => number;
export const writeInput: (sessionId: number, data: Uint8Array) => number;
export const resizeTerminal: (sessionId: number, cols: number, rows: number) => number;
export const disconnect: (sessionId: number) => number;
export const monitorQuery: (sessionId: number) => number;

// SFTP
export const sftpList: (sessionId: number, path: string) => number;
export const sftpMkdir: (sessionId: number, path: string) => number;
export const sftpRm: (sessionId: number, path: string, isDir: number) => number;
export const sftpRename: (sessionId: number, from: string, to: string) => number;
export const sftpReadText: (sessionId: number, path: string) => number;
export const sftpWriteText: (sessionId: number, path: string, content: string) => number;
export const sftpClose: (sessionId: number) => number;
