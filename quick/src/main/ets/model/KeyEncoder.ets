// 终端按键编码：ArkUI KeyEvent → 发送给远端 shell 的字节序列
// 覆盖 Ctrl 组合键、Shift 符号、功能键与方向键的 ANSI 转义序列。
import { KeyCode } from '@kit.InputKit';
import { util } from '@kit.ArkTS';

const encoder: util.TextEncoder = new util.TextEncoder();

// 数字键带 Shift 时的符号表（与 US 键盘布局一致）
const NUM_SHIFT: string = ')!@#$%^&*(';

export class KeyEncoder {
  // 字符串 → UTF-8 字节
  static strBytes(s: string): Uint8Array {
    return encoder.encodeInto(s);
  }

  // 编码按键。ctrlDown/shiftDown 由调用方维护（物理键盘可能丢失 up 事件）
  static encode(e: KeyEvent, ctrlDown: boolean, shiftDown: boolean): Uint8Array {
    const kc: number = e.keyCode;
    // Ctrl + A~Z → 0x01~0x1A（Ctrl+C 即 0x03）
    if (ctrlDown) {
      if (kc >= KeyCode.KEYCODE_A && kc <= KeyCode.KEYCODE_Z) {
        return new Uint8Array([kc - KeyCode.KEYCODE_A + 1]);
      }
      return new Uint8Array([]);
    }
    // 数字行（Shift 取上档符号）
    if (kc >= KeyCode.KEYCODE_0 && kc <= KeyCode.KEYCODE_9) {
      const idx: number = kc - KeyCode.KEYCODE_0;
      return KeyEncoder.strBytes(shiftDown ? NUM_SHIFT.charAt(idx) : String(idx));
    }
    // 字母（Shift 转大写）
    if (kc >= KeyCode.KEYCODE_A && kc <= KeyCode.KEYCODE_Z) {
      const base: string = String.fromCharCode(97 + (kc - KeyCode.KEYCODE_A));
      return KeyEncoder.strBytes(shiftDown ? base.toUpperCase() : base);
    }
    switch (kc) {
      case KeyCode.KEYCODE_SPACE:
        return new Uint8Array([32]);
      case KeyCode.KEYCODE_GRAVE:
        return KeyEncoder.strBytes(shiftDown ? '~' : '`');
      case KeyCode.KEYCODE_MINUS:
        return KeyEncoder.strBytes(shiftDown ? '_' : '-');
      case KeyCode.KEYCODE_EQUALS:
        return KeyEncoder.strBytes(shiftDown ? '+' : '=');
      case KeyCode.KEYCODE_LEFT_BRACKET:
        return KeyEncoder.strBytes(shiftDown ? '{' : '[');
      case KeyCode.KEYCODE_RIGHT_BRACKET:
        return KeyEncoder.strBytes(shiftDown ? '}' : ']');
      case KeyCode.KEYCODE_BACKSLASH:
        return KeyEncoder.strBytes(shiftDown ? '|' : '\\');
      case KeyCode.KEYCODE_SEMICOLON:
        return KeyEncoder.strBytes(shiftDown ? ':' : ';');
      case KeyCode.KEYCODE_APOSTROPHE:
        return KeyEncoder.strBytes(shiftDown ? '"' : "'");
      case KeyCode.KEYCODE_COMMA:
        return KeyEncoder.strBytes(shiftDown ? '<' : ',');
      case KeyCode.KEYCODE_PERIOD:
        return KeyEncoder.strBytes(shiftDown ? '>' : '.');
      case KeyCode.KEYCODE_SLASH:
        return KeyEncoder.strBytes(shiftDown ? '?' : '/');
      case KeyCode.KEYCODE_AT:
        return KeyEncoder.strBytes('@');
      case KeyCode.KEYCODE_PLUS:
        return KeyEncoder.strBytes('+');
      case KeyCode.KEYCODE_ENTER:
        return new Uint8Array([13]);
      case KeyCode.KEYCODE_DEL:
        return new Uint8Array([127]);
      case KeyCode.KEYCODE_TAB:
        return new Uint8Array([9]);
      case KeyCode.KEYCODE_ESCAPE:
        return new Uint8Array([27]);
      case KeyCode.KEYCODE_DPAD_UP:
        return KeyEncoder.strBytes('\x1b[A');
      case KeyCode.KEYCODE_DPAD_DOWN:
        return KeyEncoder.strBytes('\x1b[B');
      case KeyCode.KEYCODE_DPAD_RIGHT:
        return KeyEncoder.strBytes('\x1b[C');
      case KeyCode.KEYCODE_DPAD_LEFT:
        return KeyEncoder.strBytes('\x1b[D');
      case KeyCode.KEYCODE_MOVE_HOME:
        return KeyEncoder.strBytes('\x1b[H');
      case KeyCode.KEYCODE_MOVE_END:
        return KeyEncoder.strBytes('\x1b[F');
      case KeyCode.KEYCODE_PAGE_UP:
        return KeyEncoder.strBytes('\x1b[5~');
      case KeyCode.KEYCODE_PAGE_DOWN:
        return KeyEncoder.strBytes('\x1b[6~');
      case KeyCode.KEYCODE_INSERT:
        return KeyEncoder.strBytes('\x1b[2~');
      case KeyCode.KEYCODE_FORWARD_DEL:
        return KeyEncoder.strBytes('\x1b[3~');
      default:
        break;
    }
    return new Uint8Array([]);
  }
}
