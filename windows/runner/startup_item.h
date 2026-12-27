#ifndef RUNNER_STARTUP_ITEM_H_
#define RUNNER_STARTUP_ITEM_H_

#include <optional>
#include <string>

// No argument is a read-only check. Only a direct switch change writes.
std::string StartupItemStatus(std::optional<bool> enable = std::nullopt);

#endif  // RUNNER_STARTUP_ITEM_H_
