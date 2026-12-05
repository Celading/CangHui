# Interface and manual synchronization

Every public interface addition or removal must update the corresponding manual material in the same change.

The public API index belongs under `manual/api/`. Explanatory behavior, migration rules, and platform constraints belong under `manual/docs/` or `manual/reference/`. The audit lane checks source diffs for public declarations and requires a manual change when such a change is present.

An implementation-only change can omit a manual edit when it does not alter the public interface or its documented behavior.
