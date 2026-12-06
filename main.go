package main

import (
	"fmt"
	"log"
	"os"
	"os/signal"
	"syscall"
)

func main() {
	if output, err := cameraLog("droprcam"); err == nil {
		defer output.Close()
		os.Stdout, os.Stderr = output, output
		log.SetOutput(output)
	} else {
		log.Printf("Could not open syslog output: %v", err)
	}
	fmt.Println("======================================")
	fmt.Println("      Dropcam Connect Replacement     ")
	fmt.Println("======================================")

	// 1. Initialize Hardware (ALSA, GPIOs, mediaserver)
	if err := InitHardware(); err != nil {
		log.Fatalf("Failed to initialize hardware: %v", err)
	}

	// 2. Start RTSP Multiplexer in a goroutine
	defer stopMedia()
	streamFailure := make(chan error, 1)
	if active.framedVideo {
		go func() { streamFailure <- StartStreamMuxer() }()
	}

	// 3. Start HTTP API
	go func() {
		if err := StartAPI(); err != nil {
			log.Printf("HTTP API stopped: %v", err)
		}
	}()

	// Wait for termination signal
	c := make(chan os.Signal, 1)
	signal.Notify(c, os.Interrupt, syscall.SIGTERM)
	select {
	case <-c:
	case err := <-streamFailure:
		log.Printf("Video stream stopped: %v. Restarting through boot supervisor.", err)
	}

	fmt.Println("\nShutting down Dropcam Daemon...")
}
