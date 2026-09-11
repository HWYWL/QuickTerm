#pragma once

namespace quickterm::net {

#if defined(__GNUC__) || defined(__clang__)
#define QUICKTERM_NETWORK_OBSERVER_HIDDEN __attribute__((visibility("hidden")))
#else
#define QUICKTERM_NETWORK_OBSERVER_HIDDEN
#endif

/**
 * Keeps the process-wide default-network observer registered for a native
 * consumer that is not represented by ExtensionLoader's SessionContext.
 * Every successful acquire must be paired with one release.
 */
QUICKTERM_NETWORK_OBSERVER_HIDDEN
bool AcquireProcessNetworkObserverLease() noexcept;

QUICKTERM_NETWORK_OBSERVER_HIDDEN
void ReleaseProcessNetworkObserverLease() noexcept;

#undef QUICKTERM_NETWORK_OBSERVER_HIDDEN

} // namespace quickterm::net
