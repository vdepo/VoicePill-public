using System;
using System.Runtime.InteropServices;

namespace VoicePill.Windows;

internal static class NativeMethods
{
    internal const int HotkeyMessage = 0x0312;
    internal const int ExtendedStyle = -20;
    internal const int NoActivate = 0x08000000;
    internal const int ToolWindow = 0x80;
    internal const uint HotkeyModifiers = 0x0002 | 0x0004 | 0x4000; // Control, Shift, no repeat.
    internal const uint Space = 0x20;
    internal const ushort Control = 0x11;
    internal const ushort Shift = 0x10;
    internal const ushort Alt = 0x12;
    internal const ushort LeftWin = 0x5B;
    internal const ushort RightWin = 0x5C;
    internal const ushort V = 0x56;

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    internal static extern bool RegisterHotKey(nint window, int id, uint modifiers, uint key);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    internal static extern bool UnregisterHotKey(nint window, int id);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    internal static extern nint GetWindowLongPtr(nint window, int index);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    internal static extern nint SetWindowLongPtr(nint window, int index, nint value);

    [DllImport("user32.dll")]
    internal static extern nint GetForegroundWindow();

    [DllImport("user32.dll")]
    internal static extern uint GetWindowThreadProcessId(nint window, out uint processId);

    [DllImport("user32.dll")]
    internal static extern short GetAsyncKeyState(int key);

    [DllImport("user32.dll")]
    internal static extern uint GetClipboardSequenceNumber();

    [DllImport("user32.dll", SetLastError = true)]
    internal static extern uint SendInput(uint count, Input[] inputs, int inputSize);

    [StructLayout(LayoutKind.Sequential)]
    internal struct Input
    {
        internal uint Type;
        internal InputData Data;

        internal static Input Key(ushort virtualKey, bool up = false) => new()
        {
            Type = 1,
            Data = new InputData
            {
                Keyboard = new KeyboardInput { VirtualKey = virtualKey, Flags = up ? 2u : 0u }
            }
        };
    }

    [StructLayout(LayoutKind.Explicit)]
    internal struct InputData
    {
        [FieldOffset(0)] internal KeyboardInput Keyboard;
        [FieldOffset(0)] private MouseInput Mouse; // The native union is sized by MOUSEINPUT.
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct KeyboardInput
    {
        internal ushort VirtualKey;
        internal ushort ScanCode;
        internal uint Flags;
        internal uint Time;
        internal nuint ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput
    {
        private int x;
        private int y;
        private uint mouseData;
        private uint flags;
        private uint time;
        private nuint extraInfo;
    }
}
