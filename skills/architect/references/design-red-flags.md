# Design Red Flags

> Version: 2.0.4 | Updated: 31-December-2026 | Architect: Karim Bhalwani |

Screen every candidate module boundary and the Caller Usage Sketch against these flags before writing API Contracts (Section 3). A red flag is a reason to revise or reject the shape, not a style note. Record any flag you keep deliberately in Section 11 (Risks) with the reason.

These checks extend the existing Deep Modules, Replaceability, and Coupling Strength rules in `SKILL.md`; they do not replace them.

## 1. Shallow Module

The public interface is nearly as large as the behavior it hides.

- Callers chain several methods to finish one operation.
- Public options expose internal stages or implementation choices.
- Learning the interface does not spare the caller from learning the implementation.

A deep call chain is not a deep module. Depth means capability concentrated behind one small interface.

## 2. Information Leakage

The same internal decision (a representation, policy, or protocol detail) appears in more than one module, so changing it needs coordinated edits. Re-exporting transport or wire types is leakage: parse external data into domain types at the boundary and keep storage schemas and framework objects private.

## 3. Temporal Decomposition

Modules are cut by execution order (load, validate, transform, save) rather than by the knowledge they own, so one representation and its invariants repeat across several boundaries. Group code by the decisions it protects; steps that run at different times may still belong to one module.

## 4. Pass-Through Method

A method forwards the same arguments to another method of the same shape and hides nothing. Remove it or move responsibility to the module that completes the work. Keep a forwarding layer only when it adds policy, adaptation, or a distinct abstraction.

## 5. Split Ownership

More than one module writes the same state or holds its own copy. Editing one writer does not reveal the others, so their rules drift. Give each piece of state one owner; others read it or ask the owner to change it.

## 6. Two Ways to Do One Task

The design offers more than one path for the same operation. Agents copy whichever path they find first, so every path keeps gaining callers. Keep one path, migrate callers, and delete the others in the same change.

## 7. Importable Internals

Callers can import a module's internals. Agents take the shortest path that compiles, so internals silently become interface. Make internals unreachable from outside (package-private naming, `__all__`, export maps, or an import-linter rule) so an outside import fails the build.

## 8. Hand-Synced List

Two or more places enumerate the same items, and adding one means editing every list. Keep one source list and derive the rest. If a list cannot be derived, add a check that fails the build when the lists disagree.

## Attribution

Adapted and paraphrased from the `architect` skill's `design-red-flags.md` reference in [pstack](https://github.com/backnotprop/pstack) by Lauren Tan, MIT License.
