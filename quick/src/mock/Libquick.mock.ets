const NativeMock: Record<string, Object> = {
  'add': (a: number, b: number) => {
    return a + b;
  },
  'version': () => {
    return 'quickcore-mock-0.1.0';
  },
  'strLen': (s: string) => {
    return s.length;
  },
  'setEventCallback': (cb: (sessionId: number, type: number, data: Uint8Array) => void) => {
    // mock 模式下不产生真实事件
  },
  'createSession': (sessionId: number, host: string, port: number, user: string, password: string) => {
    return 0;
  },
  'writeInput': (sessionId: number, data: Uint8Array) => {
    return 0;
  },
  'resizeTerminal': (sessionId: number, cols: number, rows: number) => {
    return 0;
  },
  'viewTerminal': (sessionId: number, offset: number) => {
    return 0;
  },
  'disconnect': (sessionId: number) => {
    return 0;
  },
  'monitorQuery': (sessionId: number) => {
    return 0;
  },
  'sftpList': (sessionId: number, path: string) => {
    return 0;
  },
  'sftpMkdir': (sessionId: number, path: string) => {
    return 0;
  },
  'sftpRm': (sessionId: number, path: string, isDir: number) => {
    return 0;
  },
  'sftpRename': (sessionId: number, from: string, to: string) => {
    return 0;
  },
  'sftpReadText': (sessionId: number, path: string) => {
    return 0;
  },
  'sftpWriteText': (sessionId: number, path: string, content: string) => {
    return 0;
  },
  'sftpClose': (sessionId: number) => {
    return 0;
  },
};

export default NativeMock;
