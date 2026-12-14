module BuliaoMpv
  def self.integrate(installer, platform)
    name = "media_kit_libs_#{platform == 'macos' ? 'macos' : 'ios'}_video"
    script = File.join(installer.sandbox.root, 'Target Support Files', name, "#{name}-xcframeworks.sh")
    raise "Missing CocoaPods mpv copy script: #{script}" unless File.file?(script)
    target = installer.pods_project.targets.find { |item| item.name == name }
    phase = target&.shell_script_build_phases&.find { |item| item.name == '[CP] Copy XCFrameworks' }
    raise "Missing CocoaPods mpv build phase: #{name}" unless phase
    phase.always_out_of_date = '1'
    installer.pods_project.save
    marker = '# Buliao pinned Apple mpv dependency set'
    content = File.read(script).split(marker, 2).first
    content = content.split('# Buliao iOS pixel-buffer backend', 2).first
    File.write(script, content.rstrip + "\n" + marker + "\n" + <<~SH)
      buliao_mpv_platform="#{platform}"
      if [[ "${PLATFORM_NAME}" == "iphonesimulator" ]]; then
        buliao_mpv_platform="iossimulator"
      fi
      buliao_mpv_arch="arm64"
      if [[ "${buliao_mpv_platform}" != "ios" ]]; then
        buliao_mpv_arch="universal"
      fi
      buliao_mpv_root="${PODS_ROOT}/../../native/build/darwin-mpv/${buliao_mpv_platform}-${buliao_mpv_arch}/Frameworks"
      if [[ ! -d "${buliao_mpv_root}/Mpv.framework" ]]; then
        echo "error: Missing mpv 0.42.0 dependencies. Run python3 native/darwin_mpv/build.py --platform ${buliao_mpv_platform} --arch ${buliao_mpv_arch}"
        exit 1
      fi
      for buliao_mpv_framework in "${buliao_mpv_root}"/*.framework; do
        buliao_mpv_name="$(basename "${buliao_mpv_framework}" .framework)"
        buliao_mpv_target="${PODS_XCFRAMEWORKS_BUILD_DIR}/#{name}/${buliao_mpv_name}.framework"
        if [[ ! -d "${buliao_mpv_target}" ]]; then
          echo "error: No CocoaPods framework destination for ${buliao_mpv_name}"
          exit 1
        fi
        cp "${buliao_mpv_framework}/${buliao_mpv_name}" "${buliao_mpv_target}/${buliao_mpv_name}"
      done
    SH
  end
end
