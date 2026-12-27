#ifndef RUNNER_SPEECH_PLAYER_H_
#define RUNNER_SPEECH_PLAYER_H_

#include <cstdint>
#include <optional>
#include <vector>

struct IMFMediaEngineEx;

// UI thread only. Audio is passed to Media Foundation in memory.
class SpeechPlayer {
 public:
  SpeechPlayer() = default;
  ~SpeechPlayer();
  SpeechPlayer(const SpeechPlayer&) = delete;
  SpeechPlayer& operator=(const SpeechPlayer&) = delete;

  bool Play(const std::vector<uint8_t>& mp3);
  void Stop();
  std::optional<bool> IsPlaying();

 private:
  bool ready_ = false;
  IMFMediaEngineEx* engine_ = nullptr;
};

#endif  // RUNNER_SPEECH_PLAYER_H_
