---
name: "Frontend Standards"
description: "React components, accessible markup to WCAG 2.2 AA, and responsive CSS. Use when writing or editing TSX, JSX, CSS, SCSS or HTML."
applyTo: "**/*.tsx, **/*.jsx, **/*.css, **/*.scss, **/*.html"
version: "2.0.2"
updated: "28-December-2026"
---

# Frontend Standards

Defaults for any UI project. If the project's design system or lint config differs, follow the project.

## React

- Write function components with hooks; no class components in new code.
- Type props with `interface` or `type`; do not wrap components in `React.FC`.
- Derive values during render instead of copying props into state.
- Use `useEffect` only to synchronize with external systems, not for data derivation.
- Give list items stable `key`s from data; use the array index only for static lists.
- Co-locate a component with its styles and tests in the same folder.

## Security

- Render API, user and model text as text. Avoid `innerHTML`, `dangerouslySetInnerHTML`, `v-html` and similar sinks; when HTML is required (for example rendered Markdown), sanitize it with a maintained library immediately before rendering.
- Never ship secrets, API keys or model credentials to the browser; call them through the backend.
- Keep tokens out of `localStorage`. Prefer a backend session with `HttpOnly`, `Secure`, `SameSite` cookies and CSRF protection.
- Hiding a button is not access control; the API must check every request.
- Set a Content Security Policy without `unsafe-inline` scripts, and show loading, empty, error and signed-out states.

## Accessibility (WCAG 2.2 AA)

- Use semantic elements (`button`, `a`, `nav`, `main`, `label`) before ARIA; never attach click handlers to a bare `div`.
- Associate every form control with a `<label>`; give images meaningful `alt`, or `alt=""` when decorative.
- Make every interaction keyboard operable with a visible focus indicator (SC 2.4.7); ensure the focused component is not entirely hidden by author-created content (SC 2.4.11).
- Make pointer targets at least 24 by 24 CSS pixels, or meet an exception in WCAG 2.5.8 (spacing, equivalent target, inline, user-agent control, or essential).
- Meet contrast of 4.5:1 for text and 3:1 for large text and UI components; never convey meaning by color alone.
- Add ARIA only when no native element fits, and never add redundant roles.

## CSS

- Build mobile-first with relative units (`rem`, `%`) and container or media queries.
- Respect `prefers-reduced-motion` and `prefers-color-scheme`.
- Use the project's design tokens or CSS custom properties instead of hard-coded colors and spacing.

## Tooling

- Lint JSX with `eslint-plugin-jsx-a11y` and test components through Testing Library role queries.
