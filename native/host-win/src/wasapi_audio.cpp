#include "sync_win/wasapi_audio.hpp"
#include "sync_win/audio_dsp.hpp"
#include "sync_win/platform_socket.hpp"

#ifdef _WIN32

#include <audioclient.h>
#include <avrt.h>
#include <mmdeviceapi.h>
#include <windows.h>

#include <algorithm>
#include <cstring>
#include <vector>

namespace sync_win {

namespace {

struct ComInitScope {
  HRESULT hr = E_FAIL;
  ComInitScope() {
    hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  }
  ~ComInitScope() {
    if (SUCCEEDED(hr)) {
      CoUninitialize();
    }
  }
};

template <typename T>
void safeRelease(T*& ptr) {
  if (ptr) {
    ptr->Release();
    ptr = nullptr;
  }
}

void convertToFloatStereo(const BYTE* data,
                          UINT32 frames,
                          const WAVEFORMATEX* fmt,
                          std::vector<float>& outInterleaved) {
  const int channels = std::max<int>(1, fmt->nChannels);
  const bool isFloat =
      (fmt->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) ||
      (fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
       reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(fmt)->SubFormat ==
           KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);

  outInterleaved.resize(static_cast<size_t>(frames) * 2);

  if (isFloat && fmt->wBitsPerSample == 32) {
    const auto* src = reinterpret_cast<const float*>(data);
    for (UINT32 i = 0; i < frames; ++i) {
      const float l = src[i * channels];
      const float r = (channels >= 2) ? src[i * channels + 1] : l;
      outInterleaved[i * 2] = l;
      outInterleaved[i * 2 + 1] = r;
    }
  } else if (fmt->wBitsPerSample == 16) {
    const auto* src = reinterpret_cast<const int16_t*>(data);
    constexpr float kInv16 = 1.0f / 32768.0f;
    for (UINT32 i = 0; i < frames; ++i) {
      const float l = static_cast<float>(src[i * channels]) * kInv16;
      const float r = (channels >= 2) ? static_cast<float>(src[i * channels + 1]) * kInv16 : l;
      outInterleaved[i * 2] = l;
      outInterleaved[i * 2 + 1] = r;
    }
  } else {
    std::fill(outInterleaved.begin(), outInterleaved.end(), 0.0f);
  }
}

} // namespace

WasapiLoopbackCapture::~WasapiLoopbackCapture() {
  stop();
}

bool WasapiLoopbackCapture::start(Pcm48kStereoFrameCallback onFrame, std::string* outError) {
  stop();
  if (!onFrame) {
    if (outError) {
      *outError = "Missing loopback frame callback";
    }
    return false;
  }
  onFrame_ = std::move(onFrame);
  running_.store(true);
  thread_ = std::thread(&WasapiLoopbackCapture::captureLoop, this);
  return true;
}

void WasapiLoopbackCapture::stop() {
  if (!running_.exchange(false)) {
    return;
  }
  if (thread_.joinable()) {
    thread_.join();
  }
}

void WasapiLoopbackCapture::captureLoop() {
  ComInitScope com;
  DWORD mmcssTaskIdx = 0;
  HANDLE mmcssHandle = AvSetMmThreadCharacteristicsW(L"Pro Audio", &mmcssTaskIdx);

  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* audioClient = nullptr;
  IAudioCaptureClient* captureClient = nullptr;
  WAVEFORMATEX* mixFormat = nullptr;

  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator),
                                nullptr,
                                CLSCTX_ALL,
                                __uuidof(IMMDeviceEnumerator),
                                reinterpret_cast<void**>(&enumerator));
  if (SUCCEEDED(hr)) {
    hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device);
  }
  if (SUCCEEDED(hr)) {
    hr = device->Activate(__uuidof(IAudioClient),
                          CLSCTX_ALL,
                          nullptr,
                          reinterpret_cast<void**>(&audioClient));
  }
  if (SUCCEEDED(hr)) {
    hr = audioClient->GetMixFormat(&mixFormat);
  }
  if (SUCCEEDED(hr)) {
    const REFERENCE_TIME bufferDuration = 200000; // 20 ms in 100-ns units
    hr = audioClient->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                 AUDCLNT_STREAMFLAGS_LOOPBACK,
                                 bufferDuration,
                                 0,
                                 mixFormat,
                                 nullptr);
  }
  if (SUCCEEDED(hr)) {
    hr = audioClient->GetService(__uuidof(IAudioCaptureClient),
                                 reinterpret_cast<void**>(&captureClient));
  }
  if (SUCCEEDED(hr)) {
    hr = audioClient->Start();
  }

  if (FAILED(hr)) {
    if (mixFormat) {
      CoTaskMemFree(mixFormat);
    }
    safeRelease(captureClient);
    safeRelease(audioClient);
    safeRelease(device);
    safeRelease(enumerator);
    if (mmcssHandle) {
      AvRevertMmThreadCharacteristics(mmcssHandle);
    }
    running_.store(false);
    return;
  }

  LinearStereoResampler resampler;
  resampler.reset(static_cast<double>(mixFormat->nSamplesPerSec), 2);

  std::vector<float> tempStereo;
  std::vector<float> fifo48k;
  fifo48k.reserve(kSyncFrameSamples * 4 * 2);

  const size_t blockFloats = static_cast<size_t>(kSyncFrameSamples) * 2;
  std::vector<float> silence480(blockFloats, 0.0f);
  int64_t lastFrameEmitUs = monotonicNowUs();

  while (running_.load()) {
    UINT32 packetLength = 0;
    hr = captureClient->GetNextPacketSize(&packetLength);
    if (FAILED(hr)) {
      break;
    }

    if (packetLength == 0) {
      Sleep(3);
      const int64_t nowUs = monotonicNowUs();
      // Keep steady 10 ms Opus cadence even when Windows render endpoint is silent/idle.
      if (nowUs - lastFrameEmitUs >= 12000) {
        lastFrameEmitUs = nowUs;
        onFrame_(silence480.data(), nowUs);
      }
      continue;
    }

    while (packetLength > 0 && running_.load()) {
      BYTE* pData = nullptr;
      UINT32 numFramesAvailable = 0;
      DWORD flags = 0;
      hr = captureClient->GetBuffer(&pData, &numFramesAvailable, &flags, nullptr, nullptr);
      if (FAILED(hr)) {
        break;
      }

      if (numFramesAvailable > 0) {
        if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || pData == nullptr) {
          tempStereo.assign(static_cast<size_t>(numFramesAvailable) * 2, 0.0f);
        } else {
          convertToFloatStereo(pData, numFramesAvailable, mixFormat, tempStereo);
        }

        const auto resampled = resampler.process(tempStereo.data(), static_cast<int>(numFramesAvailable));
        fifo48k.insert(fifo48k.end(), resampled.begin(), resampled.end());

        while (fifo48k.size() >= blockFloats) {
          lastFrameEmitUs = monotonicNowUs();
          onFrame_(fifo48k.data(), lastFrameEmitUs);
          fifo48k.erase(fifo48k.begin(), fifo48k.begin() + static_cast<ptrdiff_t>(blockFloats));
        }
      }

      captureClient->ReleaseBuffer(numFramesAvailable);
      hr = captureClient->GetNextPacketSize(&packetLength);
      if (FAILED(hr)) {
        break;
      }
    }
  }

  audioClient->Stop();
  CoTaskMemFree(mixFormat);
  safeRelease(captureClient);
  safeRelease(audioClient);
  safeRelease(device);
  safeRelease(enumerator);
  if (mmcssHandle) {
    AvRevertMmThreadCharacteristics(mmcssHandle);
  }
}

WasapiOutputPlayer::~WasapiOutputPlayer() {
  stop();
}

bool WasapiOutputPlayer::start(RenderPullCallback onPull, std::string* outError) {
  stop();
  if (!onPull) {
    if (outError) {
      *outError = "Missing WASAPI output pull callback";
    }
    return false;
  }
  onPull_ = std::move(onPull);
  running_.store(true);
  thread_ = std::thread(&WasapiOutputPlayer::renderLoop, this);
  return true;
}

void WasapiOutputPlayer::stop() {
  if (!running_.exchange(false)) {
    return;
  }
  if (thread_.joinable()) {
    thread_.join();
  }
}

void WasapiOutputPlayer::renderLoop() {
  ComInitScope com;
  DWORD mmcssTaskIdx = 0;
  HANDLE mmcssHandle = AvSetMmThreadCharacteristicsW(L"Pro Audio", &mmcssTaskIdx);

  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* audioClient = nullptr;
  IAudioRenderClient* renderClient = nullptr;
  WAVEFORMATEX* mixFormat = nullptr;
  UINT32 bufferFrames = 0;

  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator),
                                nullptr,
                                CLSCTX_ALL,
                                __uuidof(IMMDeviceEnumerator),
                                reinterpret_cast<void**>(&enumerator));
  if (SUCCEEDED(hr)) {
    hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device);
  }
  if (SUCCEEDED(hr)) {
    hr = device->Activate(__uuidof(IAudioClient),
                          CLSCTX_ALL,
                          nullptr,
                          reinterpret_cast<void**>(&audioClient));
  }
  if (SUCCEEDED(hr)) {
    hr = audioClient->GetMixFormat(&mixFormat);
  }
  if (SUCCEEDED(hr)) {
    sampleRate_.store(static_cast<int>(mixFormat->nSamplesPerSec));
    const REFERENCE_TIME bufferDuration = 200000; // 20 ms
    hr = audioClient->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, bufferDuration, 0, mixFormat, nullptr);
  }
  if (SUCCEEDED(hr)) {
    hr = audioClient->GetBufferSize(&bufferFrames);
  }
  if (SUCCEEDED(hr)) {
    hr = audioClient->GetService(__uuidof(IAudioRenderClient),
                                 reinterpret_cast<void**>(&renderClient));
  }
  if (SUCCEEDED(hr)) {
    hr = audioClient->Start();
  }

  if (FAILED(hr)) {
    if (mixFormat) {
      CoTaskMemFree(mixFormat);
    }
    safeRelease(renderClient);
    safeRelease(audioClient);
    safeRelease(device);
    safeRelease(enumerator);
    if (mmcssHandle) {
      AvRevertMmThreadCharacteristics(mmcssHandle);
    }
    running_.store(false);
    return;
  }

  std::vector<float> pullBuf;
  while (running_.load()) {
    UINT32 padding = 0;
    hr = audioClient->GetCurrentPadding(&padding);
    if (FAILED(hr)) {
      break;
    }

    const UINT32 avail = (bufferFrames > padding) ? (bufferFrames - padding) : 0;
    if (avail == 0) {
      Sleep(2);
      continue;
    }

    BYTE* dst = nullptr;
    hr = renderClient->GetBuffer(avail, &dst);
    if (FAILED(hr)) {
      break;
    }

    pullBuf.assign(static_cast<size_t>(avail) * 2, 0.0f);
    onPull_(pullBuf.data(), static_cast<int>(avail), monotonicNowUs());

    const int channels = std::max<int>(1, mixFormat->nChannels);
    auto* outFloat = reinterpret_cast<float*>(dst);
    for (UINT32 i = 0; i < avail; ++i) {
      outFloat[i * channels] = pullBuf[i * 2];
      if (channels >= 2) {
        outFloat[i * channels + 1] = pullBuf[i * 2 + 1];
      }
      for (int c = 2; c < channels; ++c) {
        outFloat[i * channels + c] = 0.0f;
      }
    }

    renderClient->ReleaseBuffer(avail, 0);
    Sleep(2);
  }

  audioClient->Stop();
  CoTaskMemFree(mixFormat);
  safeRelease(renderClient);
  safeRelease(audioClient);
  safeRelease(device);
  safeRelease(enumerator);
  if (mmcssHandle) {
    AvRevertMmThreadCharacteristics(mmcssHandle);
  }
}

} // namespace sync_win

#endif // _WIN32
