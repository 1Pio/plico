#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <unistd.h>

#include <array>
#include <charconv>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <thread>

using Clock = std::chrono::steady_clock;

struct Sample {
  Clock::time_point time = Clock::now();
  std::map<pid_t, uint64_t> starts;
  uint64_t cpu = 0, interrupts = 0, package = 0, bytes = 0, rootBytes = 0;

  void collect(pid_t pid) {
    rusage_info_v1 r{};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V1, reinterpret_cast<rusage_info_t*>(&r))) {
      perror("proc_pid_rusage");
      std::exit(1);
    }
    if (starts.empty()) rootBytes = r.ri_phys_footprint;
    if (!starts.emplace(pid, r.ri_proc_start_abstime).second) {
      std::fputs("Process appeared twice in tree\n", stderr);
      std::exit(1);
    }
    cpu += r.ri_user_time + r.ri_system_time + r.ri_child_user_time + r.ri_child_system_time;
    interrupts += r.ri_interrupt_wkups + r.ri_child_interrupt_wkups;
    package += r.ri_pkg_idle_wkups + r.ri_child_pkg_idle_wkups;
    bytes += r.ri_phys_footprint;

    std::array<pid_t, 256> children{};
    int n = proc_listchildpids(pid, children.data(), sizeof(children));
    if (n < 0 || n >= static_cast<int>(children.size())) {
      std::fputs("Cannot enumerate all children\n", stderr);
      std::exit(1);
    }
    for (int i = 0; i < n; ++i) collect(children[i]);
  }
};

int positive(const char* text) {
  int n = 0;
  auto end = text + std::strlen(text);
  auto res = std::from_chars(text, end, n);
  return res.ec == std::errc{} && res.ptr == end && n > 0 ? n : 0;
}

int main(int argc, char** argv) {
  if (argc != 3 || positive(argv[1]) <= 1 || !positive(argv[2])) {
    std::fputs("Usage: idle PID SECONDS\n", stderr);
    return 2;
  }
  pid_t pid = positive(argv[1]);
  Sample a;
  a.collect(pid);
  std::this_thread::sleep_for(std::chrono::seconds(positive(argv[2])));
  Sample b;
  b.collect(pid);
  if (a.starts != b.starts || b.cpu < a.cpu || b.interrupts < a.interrupts ||
      b.package < a.package) {
    std::fputs("Unstable process tree or counters, repeat after warmup\n", stderr);
    return 1;
  }
  double seconds = std::chrono::duration<double>(b.time - a.time).count();
  mach_timebase_info_data_t timebase{};
  if (mach_timebase_info(&timebase) != KERN_SUCCESS) return 1;
  double nanos = static_cast<double>(b.cpu - a.cpu) * timebase.numer / timebase.denom;
  constexpr double mib = 1024 * 1024;
  std::printf(
      "{\"seconds\":%.4f,\"processes\":%zu,\"cpu_pct_one_core\":%.5f,"
      "\"interrupt_wakeups_s\":%.3f,\"package_idle_wakeups_s\":%.3f,"
      "\"tree_mib_start\":%.3f,\"tree_mib_end\":%.3f,\"helpers_mib_end\":%.3f}\n",
      seconds, b.starts.size(), nanos / 1e7 / seconds,
      (b.interrupts - a.interrupts) / seconds, (b.package - a.package) / seconds,
      a.bytes / mib, b.bytes / mib, (b.bytes - b.rootBytes) / mib);
}
