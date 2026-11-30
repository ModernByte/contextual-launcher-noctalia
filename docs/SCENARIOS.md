# Contextual Launcher — Scenarios & UX Flows (Noctalia)

## Primary UX Flows

### 1. Developer — Source File Focused
1. User is editing `AuthService.cs` in the IDE.
2. Presses the Contextual hotkey (or opens launcher with contextual section).
3. Sees:
   - Open on GitHub
   - Create Pull Request
   - Ask AI to explain this file
   - Generate unit tests
   - Run tests for current file
   - Copy file path / relative path
4. Chooses “Ask AI…” → result streams or opens in a side note.

### 2. Browser — GitHub PR
1. Focused tab is a Pull Request.
2. Contextual actions:
   - Checkout this PR
   - Summarize changes (AI)
   - Copy PR link
   - Create review comment draft
   - Open in IDE

### 3. Terminal in Git Repo
1. cwd is inside a repository.
2. Actions:
   - git status (pretty)
   - git push
   - Create branch
   - Open repo in IDE
   - Open on GitHub

### 4. Universal Selection
1. User selects any text.
2. Actions:
   - Translate
   - Search the web
   - Create note
   - Send to AI
   - Copy as Markdown / plain

### 5. Clipboard URL
1. Clipboard contains a URL.
2. Even without a special window, actions for that URL become available.

## Surfaces (reminder)

- Primary: one overlay (Quick / Command / Context)
- Optional: bar widget that only summons the overlay
- Optional later: ≤3 rows in stock launcher, same ranking rules

All surfaces share the same service, snapshot, and `executeAction` API.
