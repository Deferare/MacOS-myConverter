# MyConverter

비디오·오디오·이미지를 일괄 변환할 수 있는 Apple 플랫폼 네이티브 미디어 변환기입니다. Apple 기본 프레임워크(`AVFoundation`, `ImageIO`)와 `ffmpeg`를 함께 사용해 MKV, WebM, FLAC, AVIF, WebP 등 폭넓은 포맷을 지원합니다.

## 타깃 구성

같은 Xcode 프로젝트(`MyConverter/MyConverter.xcodeproj`) 안에서 아래 타깃을 함께 관리합니다.

- `MyConverter`: macOS 앱. 앱 번들에 포함된 `ffmpeg` 바이너리를 실행합니다.
- `MyConverteriPad`: iOS/iPadOS 앱. `FFmpeg-iOS` 패키지를 통해 앱 프로세스 내부에서 `ffmpeg`를 호출합니다.
- `MyConverterCore`: macOS·iOS 공용 코어 프레임워크(인코딩 인자·파싱, 스테이징, 출력 경로 할당, 배치 플래너 등).
- `MyConverterCoreTests`: `MyConverterCore` 단위 테스트 타깃.

## 프로젝트 구조

```text
MyConverter/
├── MyConverter/
│   ├── App/          # 앱 진입점 및 루트 뷰 (macOS)
│   ├── ViewModels/   # @Observable 기반 ContentViewModel, SecurityScopeManager, SourceSettingsStore
│   ├── Engines/      # Video/Image 변환 엔진, FFmpegArgumentBuilder, 배치 지원
│   ├── Models/       # Video/Audio/Image 포맷 카탈로그·옵션·설정 모델
│   └── Views/        # About, Converter, FileList, Shared UI 컴포넌트
├── MyConverterCore/
│   ├── FFmpeg/       # FFmpeg 런타임·브리지·인코딩·파싱·스테이징
│   ├── Files/        # 출력 경로 할당·파일 작업·보안 범위 유틸리티
│   ├── Batch/        # 배치 변환 타입·소스 선택 플래너
│   ├── Concurrency/  # LRU 캐시·In-Flight 중복 제거·프로세스 러너
│   └── Platform/     # 플랫폼 서비스·출력 코디네이터·썸네일·사인포스트
├── MyConverteriOS/
│   ├── App/          # iOS/iPadOS 진입점·루트 뷰·레이아웃 지원
│   ├── Views/        # About, Converter, FileList 뷰
│   └── PhotoLibrary/ # PhotosUI 피커 및 임시 임포트 지원
└── Scripts/          # macOS 번들 ffmpeg 임베드 스크립트
```

## 인코딩 및 품질 정책 (LGPL 중심)

- **Auto 모드 기본 동작**: 컨테이너·코덱이 호환되고 리사이즈/필터 재인코딩이 필요 없을 때는 무손실 스트림 복사(`-c copy`) 또는 무손실 패스스루를 우선 적용합니다.
- **비디오**: VideoToolbox 하드웨어 인코더(`h264_videotoolbox`, `hevc_videotoolbox`, ProRes 등)와 LGPL 호환 소프트웨어 인코더를 사용하며, 10-bit SDR/HDR 보존 및 비지원 코덱 대상 HDR→SDR 톤매핑(`zscale` 폴백 포함)을 지원합니다. `libx264` 등 GPL 전용 인코더는 기본 경로에서 제외합니다.
- **오디오**: 무손실 PCM 비트 심도(32-bit float 헤드룸 포함) 보존과 커버 아트 매핑을 지원합니다.
- **이미지**: `ImageIO`와 `ffmpeg`를 조합해 애니메이션 GIF/WebP/APNG 및 무손실 패스스루를 지원합니다.

## 번들 ffmpeg 포함하기 (macOS)

1. `Tools/ffmpeg/build_ffmpeg_lgpl.sh`로 LGPL 기반 `ffmpeg` 바이너리를 빌드하거나 준비해 `Tools/ffmpeg/ffmpeg`에 배치합니다.
2. 실행 권한을 부여합니다 (`chmod +x Tools/ffmpeg/ffmpeg`).
3. Xcode 빌드 시 `Embed ffmpeg` Build Phase(`MyConverter/Scripts/EmbedFFmpegInApp.sh`)가 바이너리를 `MyConverter.app/Contents/Resources/ffmpeg`로 복사합니다.
4. 앱은 번들 경로(`Contents/Resources/ffmpeg`, `Contents/Resources/bin/ffmpeg`, `Contents/MacOS/ffmpeg`)를 우선 탐색하고, 없을 때만 시스템 PATH의 `ffmpeg`를 사용합니다.

## iOS FFmpeg 브리지

iOS/iPadOS 타깃은 외부 프로세스를 실행하지 않고 `FFmpeg-iOS` Swift Package가 제공하는 `FFmpegSupport` 브리지를 통해 프로세스 내부에서 `FFmpeg_main`을 호출합니다.

- 패키지 해상도: `xcodebuild -resolvePackageDependencies -project MyConverter/MyConverter.xcodeproj -scheme MyConverteriPad`
- iPhone 빌드: `xcodebuild -project MyConverter/MyConverter.xcodeproj -scheme MyConverteriPad -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.4' build`
- iPad 빌드: `xcodebuild -project MyConverter/MyConverter.xcodeproj -scheme MyConverteriPad -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5),OS=26.4' build`

## 라이선스 주의

1. 상용·공개 배포 전 실제 `ffmpeg` 빌드 옵션(`--enable-gpl` 비활성화 여부)과 라이선스 고지 문서를 확인하세요.
2. iOS 타깃은 [`FFmpeg-iOS`](https://github.com/kewlbear/FFmpeg-iOS.git)와 [`FFmpeg-iOS-Support`](https://github.com/kewlbear/FFmpeg-iOS-Support.git)(LGPL 계열)에 의존하므로 배포 시 라이선스 고지 및 소스 제공 요건을 준수해야 합니다.
