//! Capability helpers (minimal).
//!
//! Kept: `RecentOutputStore` (depended on by `session`). Dropped for the initial
//! SSH milestone: `catalog`/`policy`/`scope`/`sftp`/`terminal` (Agent capability
//! catalog tied to `mcp` / `ai`, deferred).

mod recent_output;

pub use recent_output::RecentOutputStore;
