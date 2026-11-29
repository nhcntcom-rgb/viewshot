// Shared helpers for every viewshot window.
const TAURI = window.__TAURI__;
const invoke = TAURI.core.invoke;
const shotUrl = (path) => TAURI.core.convertFileSrc(path, 'shot');
const VI = (navigator.language || '').toLowerCase().startsWith('vi');
const T = (vi, en) => (VI ? vi : en);
const IS_MAC = navigator.platform.toUpperCase().includes('MAC');
const MOD = IS_MAC ? '⌘' : 'Ctrl+';
const dpi = TAURI.dpi || TAURI.window;
const currentWindow = () => TAURI.window.getCurrentWindow();
document.addEventListener('contextmenu', (e) => e.preventDefault());
