package main

import (
	"fmt"
	"os"
	"os/exec"
	"strings"
	"time"
)

// Dropcam HD (hwver 1 and 2) and Dropcam Pro hwver 3 do not share a sensor
// or a GPIO map. Pin numbers come from wiki/gpios.md. The Pro VIN mode and
// bayer pattern come from the on-camera /etc/dropcam/encode-crownroyal.cfg,
// which selects AMBA_VIDEO_MODE_2304x1296 for the AR0330. Native encode size
// is the 1920x1080 reported by /etc/dropcam.conf for hwver 3.
type boardProfile struct {
	name           string
	framedVideo    bool
	sensorArg      string
	encodeCfg      string
	alsa           string
	audioPCMConfig string
	irStrobe       string
	irDir          string
	ledYellow      string
	ledBlue        string
	ledRed         string
	alsInput       string
}

var active = hdProfile

const audioPCMConfigPath = "/tmp/droprcam-pcm.conf"

var hdProfile = boardProfile{
	name:      "Dropcam HD",
	sensorArg: "--ov9710",
	encodeCfg: `vin_mode        = 65524
vin_framerate   = 17083750
vout_type       = 1
vout_mode       = 65520
vin_mirror      = 0
vin_bayer       = 1
s0_type         = 1
s0_width        = 1280
s0_height       = 720
s0_brc          = 1
s0_vbr_min_bps  = 500000
s0_vbr_max_bps  = 1500000
s0_N            = 30
s0_start        = 1
s1_type         = 0
s2_type         = 0
s3_type         = 0
`,
	alsa: `
		amixer -q sset 'Input Mux',0 'Both Mic'
		amixer -q sset 'Mic Gain',0 '+20db'
		amixer -q sset 'Speaker Enable',0 on
		amixer -q sset 'Speaker Gain',0 '+12.65db'
		amixer -q sset 'Speaker Mixer SP',0 on
		amixer -q sset 'ALC',0 on
	`,
	irStrobe:  "45",
	irDir:     "46",
	ledYellow: "89",
	ledBlue:   "88",
	ledRed:    "90",
	alsInput:  "31",
}

var proV3Profile = boardProfile{
	name:        "Dropcam Pro version 3",
	framedVideo: true,
	sensorArg:   "--ar0330",
	encodeCfg: `vin_mode        = 30
vin_framerate   = 17083750
vout_type       = 1
vout_mode       = 65520
vin_bayer       = 1
s0_type         = 1
s0_width        = 1920
s0_height       = 1080
s0_enc_fps      = 34167500
s0_brc          = 0
s0_cbr_avg_bps  = 1000000
s0_N            = 15
s0_start        = 1
s1_type         = 0
s2_type         = 0
s3_type         = 0
`,
	// WM8974 simple controls. The AK4642 names are not on this codec.
	// MicP/MicN feed the capture PGA; Aux is left off. Speaker Mixer PCM
	// and Mono are the playback path used by the stock driver.
	alsa: `
		amixer -q sset 'Input PGA MicP',0 on
		amixer -q sset 'Input PGA MicN',0 on
		amixer -q sset 'Input PGA Aux',0 off
		amixer -q sset 'Capture Boost(+20dB)',0 on
		amixer -q sset 'Capture PGA',0 63
		amixer -q sset 'ALC Enable',0 on
		amixer -q sset 'Speaker',0 37
		amixer -q sset 'Speaker',0 on
		amixer -q sset 'Speaker Mixer PCM',0 on
		amixer -q sset 'Speaker Mixer Aux',0 off
		amixer -q sset 'Mono',0 on
	`,
	// Opening the Pro codec at 16 kHz also slows sensor capture. Keep the
	// hardware at 48 kHz and have ALSA convert the HTTP audio to 16 kHz.
	audioPCMConfig: `</usr/share/alsa/alsa.conf>
pcm.droprcam { type plug slave { pcm "hw:0,0" rate 48000 } }
`,
	irStrobe:  "88",
	irDir:     "89",
	ledYellow: "45",
	ledBlue:   "46",
	ledRed:    "90",
}

func readHWVersion() string {
	data, err := os.ReadFile("/mnt/dropcam/hwver")
	if err != nil {
		fmt.Printf("[-] Could not read /mnt/dropcam/hwver: %v\n", err)
		return ""
	}
	return strings.TrimSpace(string(data))
}

func profileFor(version string) boardProfile {
	switch version {
	case "3":
		return proV3Profile
	case "1", "2":
		return hdProfile
	default:
		if version == "" {
			fmt.Println("[-] Hardware version unknown. Using the Dropcam HD profile.")
		} else {
			fmt.Printf("[-] Hardware version %s has no profile. Using the Dropcam HD profile.\n", version)
		}
		return hdProfile
	}
}

func InitHardware() error {
	version := readHWVersion()
	active = profileFor(version)
	fmt.Printf("[+] Initializing %s (hwver %s, sensor %s)...\n", active.name, version, active.sensorArg)

	stopMedia()
	// init.sh loads the sensor and DSP microcode. These survive a daemon
	// restart, but the marker in tmpfs disappears on a cold boot.
	ready, _ := os.ReadFile("/tmp/droprcam-sensor-ready")
	if string(ready) != active.sensorArg {
		cmd := exec.Command("/usr/local/bin/init.sh", active.sensorArg)
		cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
		if err := cmd.Run(); err != nil {
			return fmt.Errorf("initialize %s: %w", active.sensorArg, err)
		}
		if err := os.WriteFile("/tmp/droprcam-sensor-ready", []byte(active.sensorArg), 0644); err != nil {
			return err
		}
	}

	if err := os.WriteFile("/tmp/encode.cfg", []byte(active.encodeCfg), 0644); err != nil {
		return fmt.Errorf("failed to write encode.cfg: %v", err)
	}

	fmt.Println("[+] Starting mediaserver...")
	args := []string{"-a"}
	if active.framedVideo {
		args = []string{"-e", "-i", "-t"}
	}
	mediaCmd := exec.Command("/usr/local/bin/mediaserver", append(args, "-f", "/tmp/encode.cfg")...)
	if err := startMedia(mediaCmd, "dropcam-media"); err != nil {
		return fmt.Errorf("start mediaserver: %w", err)
	}

	fmt.Printf("[+] Configuring ALSA for %s...\n", active.name)
	if active.audioPCMConfig != "" {
		if err := os.WriteFile(audioPCMConfigPath, []byte(active.audioPCMConfig), 0644); err != nil {
			return fmt.Errorf("write Pro audio configuration: %w", err)
		}
	}
	alsaCmd := exec.Command("sh", "-c", active.alsa)
	alsaCmd.Stdout = os.Stdout
	alsaCmd.Stderr = os.Stderr
	if err := alsaCmd.Run(); err != nil {
		fmt.Printf("[-] Warning: ALSA amixer init failed: %v\n", err)
	}

	configureGPIOs(active)

	DisableNightVision()
	SetStatusLED("blue")

	return nil
}

func stopMedia() {
	if exec.Command("pidof", "mediaserver").Run() == nil {
		exec.Command("killall", "-TERM", "mediaserver").Run()
		for i := 0; i < 20; i++ {
			if exec.Command("pidof", "mediaserver").Run() != nil {
				break
			}
			time.Sleep(100 * time.Millisecond)
		}
	}
	// Also clean up workers left behind by a previous interrupted launch.
	exec.Command("killall", "-9", "mediaserver", "image_server", "rtsp_server", "tcp_stream_server", "encode_server").Run()
}

func configureGPIOs(p boardProfile) {
	outputs := []string{"11", "16", p.irStrobe, p.irDir, p.ledYellow, p.ledBlue, p.ledRed}
	seen := map[string]bool{}
	for _, pin := range outputs {
		if pin == "" || seen[pin] {
			continue
		}
		seen[pin] = true
		exportGPIO(pin)
		setGPIODirection(pin, "out")
	}
	if p.alsInput != "" {
		exportGPIO(p.alsInput)
		setGPIODirection(p.alsInput, "in")
	}
}

func exportGPIO(pin string) {
	os.WriteFile("/sys/class/gpio/export", []byte(pin), 0644)
}

func setGPIODirection(pin, dir string) {
	os.WriteFile(fmt.Sprintf("/sys/class/gpio/gpio%s/direction", pin), []byte(dir), 0644)
}

func setGPIOValue(pin, val string) {
	os.WriteFile(fmt.Sprintf("/sys/class/gpio/gpio%s/value", pin), []byte(val), 0644)
}

func EnableNightVision() {
	setGPIOValue(active.irDir, "1")
	setGPIOValue(active.irStrobe, "1")
	time.Sleep(100 * time.Millisecond)
	setGPIOValue(active.irStrobe, "0")
	setGPIOValue("16", "1")
	os.WriteFile("/sys/class/backlight/pwm-backlight.0/brightness", []byte("1000"), 0644)
}

func DisableNightVision() {
	setGPIOValue(active.irDir, "0")
	setGPIOValue(active.irStrobe, "1")
	time.Sleep(100 * time.Millisecond)
	setGPIOValue(active.irStrobe, "0")
	os.WriteFile("/sys/class/backlight/pwm-backlight.0/brightness", []byte("0"), 0644)
	setGPIOValue("16", "0")
}

func SetStatusLED(color string) {
	setGPIOValue(active.ledBlue, "0")
	setGPIOValue(active.ledYellow, "0")
	setGPIOValue(active.ledRed, "0")

	switch color {
	case "blue":
		setGPIOValue(active.ledBlue, "1")
	case "yellow":
		setGPIOValue(active.ledYellow, "1")
	case "red":
		setGPIOValue(active.ledRed, "1")
	case "white":
		setGPIOValue(active.ledBlue, "0")
		setGPIOValue(active.ledYellow, "0")
	}
}
