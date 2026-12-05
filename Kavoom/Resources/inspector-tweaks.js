/*
 * Kavoom's Chrome DevTools habits for WebKit's Web Inspector (InspectorTheming.swift runs this in the inspector's page,
 * next to inspector-theme.css). It only reaches into the inspector's own objects (WI.*), and every step checks that
 * what it needs is there first: after a WebKit update renames something, that step is skipped and the inspector keeps
 * its own behavior. window.__mnInspectorTweaks.summary says what was applied and what was skipped.
 *
 * Defaults are set once (the version below), so a choice made in the inspector afterwards stays.
 * Shortcuts follow the setting: setEnabled(false) gives the inspector its own keys back.
 */
(() => {
    "use strict";

    const DEFAULTS_VERSION = 1;

    const state = window.__mnInspectorTweaks ??= {applied: [], skipped: [], shortcuts: [], added: []};

    function step(name, run) {
        try {
            const outcome = run();
            if (typeof outcome === "string")
                state.skipped.push(`${name} (${outcome})`);
            else
                state.applied.push(name);
        } catch (error) {
            state.skipped.push(`${name} (${error && error.message})`);
        }
    }

    function setting(name, fallback) {
        return new WI.Setting(name, fallback);
    }

    function applyDefaults() {
        step("console shows every level", () => {
            const scopeBar = WI.consoleContentView?._scopeBar;
            const all = WI.LogContentView?.Scopes?.All;
            if (!all)
                return "no console scopes";
            const item = scopeBar?.item(all);
            if (item) {
                item.selected = true;
                return;
            }
            for (const id of Object.values(WI.LogContentView.Scopes)) {
                if (id.startsWith("log-") && !["log-all-channels", "log-media", "log-mediasource", "log-webrtc"].includes(id))
                    setting(`scopebaritem-${id}`, false).value = id === all;
            }
        });

        step("network hides Domain", () => {
            const table = WI.tabBrowser?.bestTabContentViewForClass?.(WI.NetworkTabContentView)?._networkTableContentView?._table;
            const column = table?.columnWithIdentifier?.("domain");
            if (column) {
                table.hideColumn(column);
                return;
            }
            const visibility = setting("network-table-column-visibility", {});
            visibility.value = {...visibility.value, domain: false};
        });

        step("styles keeps :hov closed", () => {
            const panels = WI.tabBrowser?.detailsSidebar?.sidebarPanels ?? [];
            const rules = panels.find((panel) => panel.identifier === "style-rules");
            const toggled = rules?._forcedPseudoClassContainerToggledSetting;
            if (toggled) {
                toggled.value = false;
                rules._updateForcedPseudoClassContainer?.();
                return;
            }
            setting("style-rules-forced-pseudo-class-container-toggled", true).value = false;
        });

        step("sources doesn't wrap lines", () => {
            const wrapping = WI.settings?.enableLineWrapping;
            if (!wrapping)
                return "no line wrapping setting";
            wrapping.value = false;
        });
    }

    function addShortcut(name, modifiers, key, action) {
        step(name, () => {
            if (!key)
                return "no key";
            if (typeof action !== "function")
                return "no action";
            state.shortcuts.push(new WI.KeyboardShortcut(modifiers, key, (event) => action(event)));
        });
    }

    function installShortcuts() {
        const {Modifier, Key} = WI.KeyboardShortcut;
        const command = Modifier.CommandOrControl;
        const tabs = WI.tabBrowser;

        addShortcut("⌘] next panel", command, new WI.Key(221, "]"), tabs?._showNextTab?.bind(tabs));
        addShortcut("⌘[ previous panel", command, new WI.Key(219, "["), tabs?._showPreviousTab?.bind(tabs));
        addShortcut("⌘O open file", command, "O", WI._showOpenResourceDialog);
        addShortcut("⌘⌥F search all files", command | Modifier.Option, "F", WI._focusSearchField);

        // The inspector turns its own F8 (step out) on whenever the page pauses, so turning it off doesn't hold: it
        // keeps the key and pauses or resumes instead, and Kavoom's F8 covers the time it's off, while the page runs.
        step("F8 pauses and resumes", () => {
            const stepOut = WI.stepOutKeyboardShortcut;
            if (!stepOut || stepOut.key?.keyCode !== Key.F8?.keyCode || !WI.debuggerPauseResumeToggle)
                return "no F8 shortcut";
            state.stepOut = {shortcut: stepOut, callback: stepOut.callback};
            state.shortcuts.push(new WI.KeyboardShortcut(null, Key.F8, WI.debuggerPauseResumeToggle));
        });
        addShortcut("F10 steps over", null, Key.F10, WI.debuggerStepOver);
        addShortcut("F11 steps into", null, Key.F11, WI.debuggerStepInto);
        addShortcut("⇧F11 steps out", Modifier.Shift, Key.F11, WI.debuggerStepOut);
    }

    // Layout: Kavoom adds its own buttons and leaves the inspector's where they are, so the inspector can keep rebuilding
    // its bars. Kavoom's buttons press the inspector's (hidden) ones or call the same functions. Moving and hiding is CSS in
    // inspector-theme.css under body.mn-chrome-layout, which is only set once the buttons are in place.

    const SVG_NS = "http://www.w3.org/2000/svg";

    function icon(pathData) {
        const svg = document.createElementNS(SVG_NS, "svg");
        svg.setAttribute("viewBox", "0 0 16 16");
        svg.setAttribute("width", "16");
        svg.setAttribute("height", "16");
        const path = document.createElementNS(SVG_NS, "path");
        path.setAttribute("d", pathData);
        path.setAttribute("fill", "currentColor");
        path.setAttribute("fill-rule", "evenodd");
        svg.append(path);
        return svg;
    }

    function button(className, title, pathData, onPress) {
        const element = document.createElement("div");
        element.className = `item button image-only mn-button ${className}`;
        element.title = title;
        element.setAttribute("role", "button");
        element.append(icon(pathData));
        element.addEventListener("mousedown", (event) => {
            if (event.button !== 0)
                return;
            event.preventDefault();
            event.stopPropagation();
            onPress(event);
        });
        state.added.push(element);
        return element;
    }

    function inspectorButton(className) {
        return document.querySelector(`.navigation-bar .item.${className}`);
    }

    function appendToggle(menu, label, checked, action) {
        menu.appendCheckboxItem(label, () => {
            try {
                action();
            } catch (error) {
                console.error("Kavoom:", label, error);
            }
        }, checked);
    }

    const DOCK_SIDES = [
        ["Dock to left", "Left", "_dockLeft"],
        ["Dock to bottom", "Bottom", "_dockBottom"],
        ["Dock to right", "Right", "_dockRight"],
        ["Undock into separate window", "Undocked", "_undock"],
    ];

    const RENDERING = [
        ["show-rulers", "Show rulers"],
        ["layer-borders", "Show compositing borders"],
        ["paint-flashing", "Paint flashing"],
    ];

    function showMoreMenu(event) {
        const menu = WI.ContextMenu.createFromEvent(event);
        for (const [label, configuration, action] of DOCK_SIDES) {
            if (typeof WI[action] === "function" && WI.DockConfiguration?.[configuration])
                appendToggle(menu, label, WI.dockConfiguration === WI.DockConfiguration[configuration], () => WI[action]());
        }
        menu.appendSeparator();
        if (WI.doesCurrentTabSupportSplitContentBrowser?.())
            menu.appendItem(WI.isShowingSplitConsole() ? "Hide console drawer" : "Show console drawer", () => WI.toggleSplitConsole());
        menu.appendItem("Search", () => WI._focusSearchField());
        menu.appendItem("Open file", () => WI._showOpenResourceDialog());
        const rendering = RENDERING.map(([className, label]) => [inspectorButton(className), label]).filter(([element]) => element);
        if (rendering.length) {
            menu.appendSeparator();
            const submenu = menu.appendSubMenuItem("Rendering");
            for (const [element, label] of rendering)
                appendToggle(submenu, label, element.classList.contains("activated"), () => element.click());
        }
        menu.appendSeparator();
        menu.appendItem("Settings", () => WI.showSettingsTab());
        menu.show();
    }

    const PREFERENCES = [
        ["prefers-color-scheme: light", "PrefersColorScheme", "Light"],
        ["prefers-color-scheme: dark", "PrefersColorScheme", "Dark"],
        ["prefers-reduced-motion: reduce", "PrefersReducedMotion", "Reduce"],
        ["prefers-contrast: more", "PrefersContrast", "More"],
    ];

    function emulationIsOn() {
        const print = inspectorButton("print-styles");
        return !!(print?.classList.contains("activated") || WI.cssManager?.overriddenUserPreferences?.size);
    }

    function showRenderingMenu(event) {
        const menu = WI.ContextMenu.createFromEvent(event);
        const print = inspectorButton("print-styles");
        if (print)
            appendToggle(menu, "Emulate CSS media type print", print.classList.contains("activated"), () => print.click());
        const overridden = WI.cssManager?.overriddenUserPreferences;
        if (overridden && typeof WI.cssManager.overrideUserPreference === "function") {
            menu.appendSeparator();
            for (const [label, name, value] of PREFERENCES) {
                const on = overridden.get(name) === value;
                appendToggle(menu, label, on, () => on ? WI.cssManager.overrideUserPreference(name) : WI.cssManager.overrideUserPreference(name, value));
            }
        }
        menu.show();
    }

    function addRenderingButton() {
        const options = document.querySelector(".sidebar > .panel.style-rules > .options-container");
        if (!options || options.querySelector(".mn-rendering"))
            return;
        const rendering = button("mn-rendering", "Toggle common rendering emulations",
            "M13.6 1.4a1.3 1.3 0 0 0-1.8 0L6.6 6.6l2.8 2.8 5.2-5.2a1.3 1.3 0 0 0 0-1.8zM5.8 7.5 3.9 9.4c-.9.9-.9 2.3-1.8 3.2-.4.4-1 .6-1.6.6.9.9 2.3 1.3 3.6 1.1 1.4-.2 2.6-1.1 3.2-2.3.3-.6.4-1.2.3-1.8z",
            showRenderingMenu);
        options.append(rendering);
        rendering.hidden = !state.enabled;
    }

    function refreshLayout() {
        addRenderingButton();
        for (const element of document.querySelectorAll(".mn-rendering"))
            element.classList.toggle("activated", emulationIsOn());
    }

    function installLayout() {
        step("top bar laid out like Chrome", () => {
            const tabBar = document.querySelector(".tab-bar");
            const navigation = tabBar?.querySelector(":scope > .navigation-bar");
            if (!navigation?.querySelector(".dock-close") || !navigation.querySelector(".inspect") || !tabBar.querySelector(":scope > .tabs"))
                return "no tab bar";
            if (typeof WI.ContextMenu?.createFromEvent !== "function")
                return "no context menu";
            // The device button asks Kavoom for a page size of its own, as Chrome's device toolbar does (InspectorTheming).
            if (window.webkit?.messageHandlers?.mnInspector && navigation.querySelector(".device-settings")) {
                const device = button("mn-device", "Toggle device toolbar",
                    "M1 2h9v11H1zM2 3v9h7V3zM11 6h4v8h-4zM12 7v6h2V7z",
                    () => window.webkit?.messageHandlers?.mnInspector?.postMessage({action: "toggleDeviceMode"}));
                device.classList.toggle("activated", !!state.deviceMode);
                tabBar.append(device);
            }
            tabBar.append(button("mn-more", "Customize and control DevTools",
                "M8 2.5a1.25 1.25 0 1 0 0 2.5 1.25 1.25 0 0 0 0-2.5zm0 4.25a1.25 1.25 0 1 0 0 2.5 1.25 1.25 0 0 0 0-2.5zM8 11a1.25 1.25 0 1 0 0 2.5A1.25 1.25 0 0 0 8 11z",
                showMoreMenu));
            state.layout = true;
        });

        step("styles has the rendering button", () => {
            if (!state.layout)
                return "no top bar";
            refreshLayout();
            let queued = false;
            state.observer = new MutationObserver(() => {
                if (queued)
                    return;
                queued = true;
                requestAnimationFrame(() => {
                    queued = false;
                    refreshLayout();
                });
            });
            state.observer.observe(document.body, {childList: true, subtree: true});
            const preferencesChanged = WI.CSSManager?.Event?.OverriddenUserPreferencesDidChange;
            if (preferencesChanged)
                WI.cssManager.addEventListener(preferencesChanged, refreshLayout);
        });
    }

    // Kavoom's symbols in place of the inspector's own glyphs, masked in the glyph's color so its states still show.
    state.setIcons = (icons) => {
        let style = document.getElementById("mn-inspector-icons");
        if (!style) {
            style = document.createElement("style");
            style.id = "mn-inspector-icons";
            document.head.append(style);
        }
        const mask = (url) => `background-color: currentColor; -webkit-mask: url("${url}") center / contain no-repeat;`;
        let css = "";
        if (icons?.inspect)
            css += `body.mn-chrome-layout .tab-bar .item.inspect > .glyph > svg { display: none; }
                body.mn-chrome-layout .tab-bar .item.inspect > .glyph { ${mask(icons.inspect)} }\n`;
        if (icons?.device)
            css += `body.mn-chrome-layout .tab-bar > .mn-device > svg { display: none; }
                body.mn-chrome-layout .tab-bar > .mn-device::before { content: ""; width: 16px; height: 16px; ${mask(icons.device)} }\n`;
        style.textContent = css;
    };

    state.setDeviceMode = (on) => {
        state.deviceMode = on;
        for (const element of document.querySelectorAll(".mn-device"))
            element.classList.toggle("activated", on);
    };

    state.setEnabled = (enabled) => {
        for (const shortcut of state.shortcuts)
            shortcut.disabled = !enabled;
        if (state.stepOut)
            state.stepOut.shortcut.callback = enabled ? WI.debuggerPauseResumeToggle : state.stepOut.callback;
        for (const element of state.added)
            element.hidden = !enabled;
        document.body.classList.toggle("mn-chrome-layout", enabled && !!state.layout);
        state.enabled = enabled;
    };

    if (!state.installed) {
        state.installed = true;
        if (!window.WI?.Setting || !WI.KeyboardShortcut || !WI.Key) {
            state.skipped.push("everything (no WI)");
        } else {
            const defaults = setting("mn-chrome-defaults", 0);
            if (defaults.value < DEFAULTS_VERSION) {
                applyDefaults();
                defaults.value = DEFAULTS_VERSION;
            }
            installShortcuts();
            installLayout();
        }
    }
    state.setEnabled(true);
    state.summary = `applied: ${state.applied.join(", ") || "none"}; skipped: ${state.skipped.join(", ") || "none"}`;
})();
