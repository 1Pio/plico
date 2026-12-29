#include "plico.h"
#include "plico/core/navigator_model.h"

#include <array>
#include <cassert>
#include <cstdio>
#include <random>
#include <vector>

using Words = std::vector<uint32_t>;

Words Pack(const plico::Layout& state) {
  Words words;
  auto append = [&](auto& list, uint32_t slot) {
    for (auto id : list) {
      words.push_back(id);
      words.push_back(slot);
    }
  };
  append(state.loose, 0);
  for (uint32_t i = 0; i < plico::kStackCount; i++) append(state.stacks[i], i + 1);
  return words;
}

int main() {
  assert(blood_thread_enter() == 0);
  std::mt19937 rng(20261227);
  for (int fixture = 0; fixture < 256; fixture++) {
    plico::Layout state;
    std::array<uint32_t, plico::kStackCount> memory{};
    uint32_t size = 1 + rng() % 64;
    for (uint32_t id = 1; id <= size; id++) {
      int target = rng() % 15;
      if (target < plico::kStackCount) {
        state.stacks[target].push_back(id);
        if (rng() % 2) state.last_active[target] = memory[target] = id;
      } else {
        state.loose.push_back(id);
      }
    }
    uint32_t candidate = 1 + rng() % size;
    plico::NavigatorModel previous;
    assert(previous.Reset(state, candidate));
    assert(previous.Begin(plico::Mode::kCommandHold));
    auto pairs = Pack(state);
    for (size_t i = 0; i < pairs.size(); i += 2)
      if (pairs[i] == candidate && pairs[i + 1]) memory[pairs[i + 1] - 1] = candidate;
    for (int event = 0; event < 128; event++) {
      int action = 1 + rng() % 6;
      int arg = action == 3 || action == 6 ? 1 + rng() % 10 : (rng() % 2 ? -1 : 1);
      switch (action) {
        case 1: previous.SelectHorizontal(arg); break;
        case 2: previous.SelectVertical(arg); break;
        case 3: previous.SelectStack(arg - 1); break;
        case 4: previous.MoveHorizontal(arg); break;
        case 5: previous.MoveVertical(arg); break;
        case 6: previous.SortToStack(arg - 1); break;
      }
      candidate = plico_step(pairs.data(), pairs.size(), candidate, memory.data(), memory.size(),
                             action, arg);
      assert(blood_last_trap_code() == 0);
      if (candidate != previous.candidate() || pairs != Pack(previous.visible())) {
        std::fprintf(stderr, "Parity failure at fixture %d, event %d, action %d arg %d\n",
                     fixture, event, action, arg);
        return 1;
      }
    }
  }
  blood_thread_leave();
  std::puts("32,768 Blood steps matched the existing C++ model in selection and order.");
}
