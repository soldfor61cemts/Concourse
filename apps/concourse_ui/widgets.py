"""Shared Concourse PyQt6 widgets: AppHeader, SideDrawerFrame (pushes content right!), MetroButton, MetroToggle."""

from __future__ import annotations

from PyQt6.QtCore import QEasingCurve, QPropertyAnimation, Qt, QTimer, pyqtSignal
from PyQt6.QtGui import QColor, QLinearGradient, QPainter, QPen
from PyQt6.QtWidgets import (
    QDialog,
    QHBoxLayout,
    QLabel,
    QPushButton,
    QSizePolicy,
    QVBoxLayout,
    QWidget,
)
from . import sound
from .theme import theme


class AboutDialog(QDialog):
    """Minimal sharp Concourse About dialog."""

    def __init__(self, app_name: str, description: str, version: str = "0.1.0", parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setWindowTitle(f"about {app_name}")
        self.setFixedWidth(360)
        self.setWindowFlags(Qt.WindowType.FramelessWindowHint | Qt.WindowType.Dialog)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(28, 26, 28, 24)
        lay.setSpacing(12)

        kicker = QLabel("concourse suite")
        kicker.setStyleSheet(f"color: {theme.accent_text}; font-family: 'JetBrains Mono', monospace; font-size: 12px; border: none;")
        lay.addWidget(kicker)

        title = QLabel(app_name)
        title.setStyleSheet(f"color: {theme.fg}; font-size: 28px; font-weight: 300; letter-spacing: -0.6px; border: none;")
        lay.addWidget(title)

        ver = QLabel(f"version {version}")
        ver.setStyleSheet(f"color: {theme.fg_dim}; font-family: 'JetBrains Mono', monospace; font-size: 12px; border: none;")
        lay.addWidget(ver)

        line = QWidget()
        line.setFixedHeight(1)
        line.setStyleSheet(f"background: {theme.border};")
        lay.addWidget(line)

        desc = QLabel(description)
        desc.setWordWrap(True)
        desc.setStyleSheet(f"color: {theme.fg_muted}; font-size: 14px; border: none;")
        lay.addWidget(desc)

        lay.addSpacing(8)
        btn_row = QHBoxLayout()
        btn_row.addStretch(1)
        ok_btn = MetroButton("close", primary=True)
        ok_btn.clicked.connect(self.accept)
        btn_row.addWidget(ok_btn)
        lay.addLayout(btn_row)

        self.setStyleSheet(f"QDialog {{ background: {theme.bg_elev}; border: 2px solid {theme.accent}; }}")


class AppHeader(QWidget):
    """Universal Concourse header:
    - Click app name -> toggles full-height LEFT side drawer that PUSHES content to the right!
    - Top-right controls: minimize (–) and close (×) only
    """

    split_requested = pyqtSignal()
    drawer_toggled = pyqtSignal()

    def __init__(
        self,
        app_name: str,
        subtitle: str = "",
        window: QWidget | None = None,
        description: str = "standalone cross-de concourse application.",
        parent: QWidget | None = None,
    ) -> None:
        super().__init__(parent)
        self.app_name = app_name
        self.description = description
        self._window = window
        self._menu_items: list[tuple[str, object, object]] = []
        self._menu_separators: set[int] = set()
        self._drawer: _PushSideDrawer | None = None
        self.setFixedHeight(58)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)

        self._layout = QHBoxLayout(self)
        self._layout.setContentsMargins(22, 0, 0, 0)
        self._layout.setSpacing(14)

        self.title_btn = QPushButton(app_name)
        self.title_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.title_btn.setToolTip(f"Click: {app_name} menu  ·  Drag: panorama multitasking")
        self.title_btn.pressed.connect(self._on_title_pressed)
        self.title_btn.released.connect(self._on_title_released)
        self.title_btn.clicked.connect(self._on_title_clicked)
        self._layout.addWidget(self.title_btn)

        self._hold_fired = False
        self._press_pos = None
        self._squeeze_timer = QTimer(self)
        self._squeeze_timer.setSingleShot(True)
        self._squeeze_timer.setInterval(260)
        self._squeeze_timer.timeout.connect(self._fire_squeeze_to_panorama)
        self.title_btn.installEventFilter(self)

        self.subtitle_lbl = QLabel(subtitle)
        self.subtitle_lbl.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Preferred)
        self._layout.addWidget(self.subtitle_lbl, 1)

        self.actions_layout = QHBoxLayout()
        self.actions_layout.setSpacing(6)
        self._layout.addLayout(self.actions_layout)

        self.btn_min = QPushButton("–")
        self.btn_min.setFixedSize(44, 34)
        self.btn_min.setCursor(Qt.CursorShape.PointingHandCursor)
        self.btn_min.setToolTip("Click: minimize  ·  Double-click: maximize / restore")
        self._min_timer = QTimer(self)
        self._min_timer.setSingleShot(True)
        self._min_timer.setInterval(230)
        self._min_timer.timeout.connect(self._on_minimize)
        self.btn_min.clicked.connect(self._on_min_btn_clicked)

        self.btn_close = QPushButton("×")
        self.btn_close.setFixedSize(44, 34)
        self.btn_close.setCursor(Qt.CursorShape.PointingHandCursor)
        self.btn_close.clicked.connect(self._on_close)

        ctrl_row = QHBoxLayout()
        ctrl_row.setContentsMargins(0, 0, 0, 0)
        ctrl_row.setSpacing(0)
        ctrl_row.addWidget(self.btn_min, 0, Qt.AlignmentFlag.AlignTop)
        ctrl_row.addWidget(self.btn_close, 0, Qt.AlignmentFlag.AlignTop)
        self._layout.addLayout(ctrl_row)

        self.apply_theme()
        theme.changed.connect(self.apply_theme)

    def add_action(self, widget: QWidget) -> None:
        self.actions_layout.addWidget(widget)

    def set_subtitle(self, text: str) -> None:
        self.subtitle_lbl.setText(text)

    def add_menu_item(self, label: str, callback, checked_getter=None) -> None:
        self._menu_items.append((label, callback, checked_getter))

    def add_menu_separator(self) -> None:
        self._menu_separators.add(len(self._menu_items))

    def attach_drawer(self, drawer: _PushSideDrawer) -> None:
        self._drawer = drawer

    def _on_title_pressed(self) -> None:
        # Do NOT clear self._press_pos here — eventFilter(MouseButtonPress) sets it first!
        self.title_btn.setStyleSheet(
            f"QPushButton {{ color: {theme.accent_text}; font-size: 28px; font-weight: 200; letter-spacing: -1px; "
            f"background: transparent; border: none; padding: 2px 6px 2px 0px; text-align: left; }}"
        )
        self._squeeze_timer.start()

    def _on_title_released(self) -> None:
        self._squeeze_timer.stop()
        self._press_pos = None
        if self._window is not None:
            self._window.setWindowOpacity(1.0)
        self.apply_theme()

    def _fire_squeeze_to_panorama(self) -> None:
        if self._hold_fired:
            return
        self._hold_fired = True
        self._press_pos = None
        if self._window is not None:
            anim = QPropertyAnimation(self._window, b"windowOpacity", self)
            anim.setDuration(140)
            anim.setStartValue(1.0)
            anim.setEndValue(0.72)
            anim.setEasingCurve(QEasingCurve.Type.OutCubic)
            anim.start()
            self._squeeze_anim = anim
        self._trigger_snap_split()
        QTimer.singleShot(260, lambda: self._window is not None and self._window.setWindowOpacity(1.0))

    def eventFilter(self, obj, event) -> bool:  # noqa: N802
        from PyQt6.QtCore import QEvent
        if obj is self.title_btn:
            if event.type() == QEvent.Type.MouseButtonPress:
                # Use widget-local event.position() (always accurate on Wayland, even when split!)
                self._press_pos = event.position()
                self._hold_fired = False
            elif event.type() == QEvent.Type.MouseMove and self._press_pos is not None and not self._hold_fired:
                delta = event.position() - self._press_pos
                if (delta.x() ** 2 + delta.y() ** 2) ** 0.5 > 10:
                    self._hold_fired = True
                    self._press_pos = None
                    self.apply_theme()
                    self._trigger_snap_split()
                    return True
            elif event.type() == QEvent.Type.MouseButtonRelease:
                self._press_pos = None
                self.apply_theme()
        return super().eventFilter(obj, event)

    def _on_title_clicked(self) -> None:
        if self._hold_fired:
            self._hold_fired = False
            return
        self.open_app_menu()

    def _trigger_snap_split(self) -> None:
        """Unified Panorama multitasking: holding app title opens Panorama."""
        sound.play("plane")
        import os, shutil, subprocess
        shell_dir = os.environ.get("CONCOURSE_SHELL")
        if not shell_dir:
            cand = os.path.expanduser("~/data/Other/Modeling/METRO/concourse-niri/shell")
            shell_dir = cand if os.path.isdir(cand) else (
                "/mnt/metro/concourse-niri/shell" if os.path.isdir("/mnt/metro/concourse-niri/shell") else os.path.expanduser("~/data/Other/Modeling/METRO/shell")
            )
        if shutil.which("quickshell"):
            subprocess.Popen(
                ["quickshell", "-p", shell_dir, "ipc", "call", "metro", "toggleTasks"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
        self.split_requested.emit()

    def open_app_menu(self) -> None:
        sound.play("toggle")
        if self._drawer is None:
            # Automatically wrap parent window's central widget if not explicitly attached!
            if self._window is not None and hasattr(self._window, "centralWidget"):
                cw = self._window.centralWidget()
                if cw is not None:
                    self._drawer = wrap_with_push_drawer(self._window, self)
        if self._drawer is not None:
            self._drawer.rebuild_items(self._menu_items, self._menu_separators, self.show_about)
            self._drawer.toggle()
        self.drawer_toggled.emit()

    def show_about(self) -> None:
        sound.play("toggle")
        dlg = AboutDialog(self.app_name, self.description, parent=self._window or self)
        dlg.exec()

    def _on_min_btn_clicked(self) -> None:
        if self._min_timer.isActive():
            self._min_timer.stop()
            self._on_toggle_maximize()
        else:
            self._min_timer.start()

    def _on_toggle_maximize(self) -> None:
        sound.play("toggle")
        if self._window is not None:
            if self._window.isMaximized():
                self._window.showNormal()
            else:
                self._window.showMaximized()

    def _on_minimize(self) -> None:
        sound.play("toggle")
        import os, shutil, subprocess
        if os.environ.get("NIRI_SOCKET") and shutil.which("niri"):
            # Niri has no minimize; park window on the named "minimized" workspace
            # start_new_session + close_fds + DEVNULL stdin prevents multi-threaded PyQt6 hangs
            subprocess.Popen(
                ["niri", "msg", "action", "move-window-to-workspace", "minimized", "--focus", "false"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
        elif os.environ.get("SWAYSOCK") and shutil.which("swaymsg"):
            # Sway ignores xdg_toplevel.set_minimized; scratchpad is Sway's real minimize!
            subprocess.Popen(
                ["swaymsg", "move", "scratchpad"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                close_fds=True,
            )
        elif self._window is not None:
            self._window.showMinimized()

    def _on_close(self) -> None:
        from PyQt6.QtWidgets import QApplication
        sound.play("toggle")
        if self._window is not None:
            self._window.close()
        # Safety net: guarantee standalone Concourse apps exit promptly even if a child widget lingered
        QTimer.singleShot(80, QApplication.quit)

    def mousePressEvent(self, event) -> None:  # noqa: N802
        # Do NOT call startSystemMove() — dragging is strictly from the app name into Panorama!
        super().mousePressEvent(event)

    def resizeEvent(self, event) -> None:  # noqa: N802
        super().resizeEvent(event)
        self.subtitle_lbl.setVisible(self.width() >= 540)

    def apply_theme(self) -> None:
        self.title_btn.setStyleSheet(
            f"QPushButton {{ color: {theme.fg}; font-size: 28px; font-weight: 200; letter-spacing: -1px; "
            f"background: transparent; border: none; padding: 2px 6px 2px 0px; text-align: left; }}"
            f"QPushButton:hover {{ color: {theme.accent_text}; }}"
        )
        self.subtitle_lbl.setStyleSheet(
            f"color: {theme.accent_text}; font-family: 'JetBrains Mono', monospace; font-size: 12px; border: none; background: transparent;"
        )
        self.btn_min.setStyleSheet(
            f"QPushButton {{ background: transparent; color: {theme.fg_muted}; border: none; font-size: 14px; padding: 0px; }}"
            f"QPushButton:hover {{ background: {theme.bg_hover}; color: {theme.fg}; }}"
        )
        self.btn_close.setStyleSheet(
            f"QPushButton {{ background: transparent; color: {theme.fg_muted}; border: none; font-size: 14px; padding: 0px; }}"
            f"QPushButton:hover {{ background: #e51400; color: #ffffff; }}"
        )
        self.update()

    def paintEvent(self, event) -> None:  # noqa: N802
        p = QPainter(self)
        p.fillRect(self.rect(), QColor(theme.bg_elev))
        if theme.glass_mode:
            grad = QLinearGradient(0, 0, 0, self.height())
            grad.setColorAt(0.0, QColor(255, 255, 255, 20 if theme.is_dark else 36))
            grad.setColorAt(1.0, QColor(0, 0, 0, 0))
            p.fillRect(self.rect(), grad)
        p.setPen(QPen(QColor(theme.border), 1))
        p.drawLine(0, self.height() - 1, self.width(), self.height() - 1)
        p.end()


class _PushSideDrawer(QWidget):
    """Full-height LEFT side drawer that smoothly PUSHES the entire app content to the right."""

    DRAWER_W = 264

    def __init__(self, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setObjectName("concoursePushDrawer")
        self.is_open = False
        self.setFixedWidth(0)

        self._lay = QVBoxLayout(self)
        self._lay.setContentsMargins(0, 22, 0, 20)
        self._lay.setSpacing(0)

        self._anim = QPropertyAnimation(self, b"maximumWidth", self)
        self._anim.setDuration(220)
        self._anim.setEasingCurve(QEasingCurve.Type.OutCubic)
        self._anim_min = QPropertyAnimation(self, b"minimumWidth", self)
        self._anim_min.setDuration(220)
        self._anim_min.setEasingCurve(QEasingCurve.Type.OutCubic)

        theme.changed.connect(self._apply_bg)
        self._apply_bg()

    def _apply_bg(self) -> None:
        self.setStyleSheet(
            f"#concoursePushDrawer {{ background: {theme.bg_elev}; border-right: 1px solid {theme.border_strong}; }}"
        )

    def _clear_layout(self) -> None:
        while self._lay.count():
            item = self._lay.takeAt(0)
            w = item.widget()
            if w is not None:
                w.deleteLater()

    def _make_row(self, label: str, callback, accent: bool = False) -> QPushButton:
        b = QPushButton(label)
        b.setFixedHeight(48)
        b.setCursor(Qt.CursorShape.PointingHandCursor)
        b.setStyleSheet(
            f"QPushButton {{ background: transparent; color: {theme.accent if accent else theme.fg}; "
            f"border: none; text-align: left; padding: 0px 24px; font-size: 20px; font-weight: 400; }}"
            f"QPushButton:hover {{ background: {theme.accent}; color: #ffffff; }}"
        )
        b.clicked.connect(lambda _=False, cb=callback: (sound.play("press"), self.close_drawer(), cb()))
        return b

    def _make_sep(self) -> QWidget:
        line = QWidget()
        line.setFixedHeight(1)
        line.setStyleSheet(f"background: {theme.border_strong}; margin: 0px 18px;")
        wrap = QWidget()
        wl = QVBoxLayout(wrap)
        wl.setContentsMargins(20, 8, 20, 8)
        wl.addWidget(line)
        return wrap

    def rebuild_items(self, items, separators: set[int], about_cb) -> None:
        self._clear_layout()
        for idx, (label, cb, checked_getter) in enumerate(items):
            if idx in separators:
                self._lay.addWidget(self._make_sep())
            prefix = ""
            if callable(checked_getter):
                prefix = "✓  " if checked_getter() else "○  "
            self._lay.addWidget(self._make_row(f"{prefix}{label}", cb))

        self._lay.addStretch(1)
        self._lay.addWidget(self._make_sep())
        self._lay.addWidget(self._make_row("about", about_cb, accent=False))

    def set_open_immediate(self, open_: bool) -> None:
        self.is_open = open_
        target = self.DRAWER_W if open_ else 0
        self.setMinimumWidth(target)
        self.setMaximumWidth(target)

    def toggle(self) -> None:
        self.is_open = not self.is_open
        start = self.width()
        end = self.DRAWER_W if self.is_open else 0
        self._anim.stop()
        self._anim_min.stop()
        self._anim.setStartValue(start)
        self._anim.setEndValue(end)
        self._anim_min.setStartValue(start)
        self._anim_min.setEndValue(end)
        self._anim.start()
        self._anim_min.start()

    def close_drawer(self) -> None:
        if self.is_open:
            self.toggle()


def wrap_with_push_drawer(window, header: AppHeader) -> _PushSideDrawer:
    """Wraps a QMainWindow's central content so opening the AppHeader menu
    pushes the ENTIRE app body smoothly to the right (true full-height side panel)."""
    old_central = window.centralWidget()
    old_layout = old_central.layout()

    # Keep the AppHeader spanning the FULL top edge; place drawer + body underneath it!
    root = QWidget()
    root_lay = QVBoxLayout(root)
    root_lay.setContentsMargins(0, 0, 0, 0)
    root_lay.setSpacing(0)

    old_layout.removeWidget(header)
    header.setParent(root)
    root_lay.addWidget(header)

    split_row = QWidget()
    split_lay = QHBoxLayout(split_row)
    split_lay.setContentsMargins(0, 0, 0, 0)
    split_lay.setSpacing(0)

    drawer = _PushSideDrawer(split_row)
    split_lay.addWidget(drawer)

    old_central.setParent(split_row)
    split_lay.addWidget(old_central, 1)

    root_lay.addWidget(split_row, 1)
    window.setCentralWidget(root)
    header.attach_drawer(drawer)
    return drawer


class MetroButton(QPushButton):
    def __init__(self, text: str, primary: bool = False, parent: QWidget | None = None) -> None:
        super().__init__(text, parent)
        self.primary = primary
        self.setFixedHeight(30)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.apply_theme()
        theme.changed.connect(self.apply_theme)

    def apply_theme(self) -> None:
        if self.primary:
            self.setStyleSheet(
                f"QPushButton {{ background: {theme.accent}; color: #ffffff; border: 1px solid {theme.accent}; "
                f"padding: 0 14px; font-family: 'Open Sans', sans-serif; font-size: 12px; }}"
                f"QPushButton:hover {{ background: {theme.accent}; border-color: {theme.fg}; }}"
            )
        else:
            self.setStyleSheet(
                f"QPushButton {{ background: transparent; color: {theme.fg_muted}; border: 1px solid {theme.border_strong}; "
                f"padding: 0 14px; font-family: 'Open Sans', sans-serif; font-size: 12px; }}"
                f"QPushButton:hover {{ background: {theme.bg_hover}; color: {theme.fg}; border-color: {theme.accent}; }}"
            )


class MetroToggle(QPushButton):
    def __init__(self, checked: bool = False, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setCheckable(True)
        self.setChecked(checked)
        self.setFixedSize(48, 22)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.toggled.connect(lambda _: (sound.play("tick"), self.update()))
        theme.changed.connect(self.update)

    def paintEvent(self, event) -> None:  # noqa: N802
        p = QPainter(self)
        on = self.isChecked()
        border_c = QColor(theme.accent if on else theme.fg)
        if on:
            p.fillRect(self.rect(), QColor(theme.accent))
        p.setPen(QPen(border_c, 2))
        p.drawRect(1, 1, self.width() - 2, self.height() - 2)
        knob_x = self.width() - 18 if on else 4
        knob_c = QColor("#ffffff" if on else theme.fg)
        p.fillRect(knob_x, 4, 14, 14, knob_c)
        p.end()
