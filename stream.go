package main

import (
	"bufio"
	"encoding/binary"
	"fmt"
	"io"
	"log"
	"net"
	"sync"
	"time"

	"github.com/bluenviron/gortsplib/v4"
	"github.com/bluenviron/gortsplib/v4/pkg/base"
	"github.com/bluenviron/gortsplib/v4/pkg/description"
	"github.com/bluenviron/gortsplib/v4/pkg/format"
	"github.com/bluenviron/gortsplib/v4/pkg/format/rtph264"
	"github.com/bluenviron/mediacommon/pkg/codecs/h264"
)

// The Pro firmware's tcp_stream_server sends complete encoder access units.
// Use one local reader for every viewer so RTSP sessions never compete for frames.
type videoFeed struct {
	mu                sync.RWMutex
	stream            *gortsplib.ServerStream
	writeErrorMu      sync.Mutex
	lastWriteErrorLog time.Time
	writeErrors       uint64
}

// A stalled viewer can drop hundreds of packets a second. Logging each one
// over USB competes with the encoder for CPU and can stall other viewers.
func (f *videoFeed) OnStreamWriteError(ctx *gortsplib.ServerHandlerOnStreamWriteErrorCtx) {
	f.writeErrorMu.Lock()
	defer f.writeErrorMu.Unlock()
	f.writeErrors++
	if time.Since(f.lastWriteErrorLog) >= 5*time.Second {
		log.Printf("RTSP write errors since last report: %d (latest: %v)", f.writeErrors, ctx.Error)
		f.lastWriteErrorLog = time.Now()
		f.writeErrors = 0
	}
}

func (f *videoFeed) lookup(path string) (*base.Response, *gortsplib.ServerStream, error) {
	if path != "/stream1" {
		return &base.Response{StatusCode: base.StatusNotFound}, nil, nil
	}
	f.mu.RLock()
	defer f.mu.RUnlock()
	if f.stream == nil {
		return &base.Response{StatusCode: base.StatusServiceUnavailable}, nil, nil
	}
	return &base.Response{StatusCode: base.StatusOK}, f.stream, nil
}

func (f *videoFeed) OnDescribe(c *gortsplib.ServerHandlerOnDescribeCtx) (*base.Response, *gortsplib.ServerStream, error) {
	return f.lookup(c.Path)
}

func (f *videoFeed) OnSetup(c *gortsplib.ServerHandlerOnSetupCtx) (*base.Response, *gortsplib.ServerStream, error) {
	return f.lookup(c.Path)
}

func (f *videoFeed) OnPlay(c *gortsplib.ServerHandlerOnPlayCtx) (*base.Response, error) {
	return &base.Response{StatusCode: base.StatusOK}, nil
}

// The firmware sends a six-byte format descriptor after a four-byte
// little-endian stream index. Each frame has a 16-byte header with size first.
func readAccessUnit(r io.Reader) ([][]byte, uint32, error) {
	var header [16]byte
	if _, err := io.ReadFull(r, header[:]); err != nil {
		return nil, 0, err
	}
	size := binary.LittleEndian.Uint32(header[:4])
	if size == 0 || size > h264.MaxAccessUnitSize {
		return nil, 0, fmt.Errorf("invalid encoder access unit size %d", size)
	}
	frame := make([]byte, size)
	if _, err := io.ReadFull(r, frame); err != nil {
		return nil, 0, err
	}
	nalus, err := h264.AnnexBUnmarshal(frame)
	// The native header carries a 90 kHz presentation timestamp.
	return nalus, binary.LittleEndian.Uint32(header[4:8]), err
}

// Pick the RTP timestamp nearest the previous one with the same low 30 bits.
// The Pro's 90 kHz clock lost a 2^30-tick epoch during the long capture.
// Adjacent access units (including reordered pictures) are much closer than
// half that period. Unsigned arithmetic also handles the normal 32-bit RTP wrap.
func extendEncoderTimestamp(previous, native uint32) uint32 {
	const period = 1 << 30
	const half = period / 2
	delta := (native - previous + half) & (period - 1)
	return previous + delta - half
}

func (f *videoFeed) publish(server *gortsplib.Server, conn net.Conn, pictureTimeout time.Duration) error {
	if err := conn.SetDeadline(time.Now().Add(10 * time.Second)); err != nil {
		return err
	}
	if _, err := conn.Write([]byte{0, 0, 0, 0}); err != nil {
		return err
	}
	var descriptor [6]byte
	if _, err := io.ReadFull(conn, descriptor[:]); err != nil {
		return err
	}
	log.Printf("Encoder connected (initial format descriptor %dx%d)", binary.LittleEndian.Uint16(descriptor[2:4]), binary.LittleEndian.Uint16(descriptor[4:6]))

	track := &format.H264{PayloadTyp: 96, PacketizationMode: 1}
	media := &description.Media{Type: description.MediaTypeVideo, Formats: []format.Format{track}}
	enc := &rtph264.Encoder{PayloadType: 96, PacketizationMode: 1, PayloadMaxSize: 1400}
	if err := enc.Init(); err != nil {
		return err
	}
	var sps, pps []byte
	var stream *gortsplib.ServerStream
	var rtpTimestamp, previousNative uint32
	defer func() {
		f.mu.Lock()
		f.stream = nil
		f.mu.Unlock()
		if stream != nil {
			stream.Close()
		}
	}()
	start := time.Now()
	frameDeadline := start.Add(pictureTimeout)
	reader := bufio.NewReaderSize(conn, 32*1024)
	for {
		if !time.Now().Before(frameDeadline) {
			return fmt.Errorf("encoder supplied no playable picture for %s", pictureTimeout)
		}
		if err := conn.SetReadDeadline(frameDeadline); err != nil {
			return err
		}
		au, timestamp, err := readAccessUnit(reader)
		if err != nil {
			return err
		}
		var picture, keyframe bool
		for _, nalu := range au {
			switch nalu[0] & 31 {
			case 1:
				picture = true
			case 5:
				picture, keyframe = true, true
			case 7:
				sps = nalu
			case 8:
				pps = nalu
			}
		}
		if stream == nil {
			if !keyframe || len(sps) == 0 || len(pps) == 0 {
				continue
			}
			rtpTimestamp = timestamp
			previousNative = timestamp
			track.SafeSetParams(sps, pps)
			stream = gortsplib.NewServerStream(server, &description.Session{Medias: []*description.Media{media}})
			f.mu.Lock()
			f.stream = stream
			f.mu.Unlock()
			log.Print("RTSP /stream1 ready")
		}
		// Metadata may keep arriving after capture stops; only picture data
		// proves the encoder is advancing.
		if picture {
			frameDeadline = time.Now().Add(pictureTimeout)
		}
		packets, err := enc.Encode(au)
		if err != nil {
			return err
		}
		now := time.Now()
		next := extendEncoderTimestamp(rtpTimestamp, timestamp)
		if next-rtpTimestamp != timestamp-previousNative {
			log.Printf("Encoder timestamp rollover: native %d -> %d, RTP step %d ticks",
				previousNative, timestamp, int32(next-rtpTimestamp))
		}
		rtpTimestamp, previousNative = next, timestamp
		for _, p := range packets {
			p.Timestamp = rtpTimestamp
			if err := stream.WritePacketRTPWithNTP(media, p, now); err != nil {
				return err
			}
		}
	}
}

func StartStreamMuxer() error {
	feed := &videoFeed{}
	server := &gortsplib.Server{Handler: feed, RTSPAddress: ":554", UDPRTPAddress: ":8000", UDPRTCPAddress: ":8001", WriteQueueSize: 1024}
	if err := server.Start(); err != nil {
		return err
	}
	defer server.Close()
	// Allow the native encoder time to enter preview during startup.
	var conn net.Conn
	var err error
	for attempt := 0; attempt < 15; attempt++ {
		conn, err = net.DialTimeout("tcp4", "127.0.0.1:2000", time.Second)
		if err == nil {
			break
		}
		time.Sleep(time.Second)
	}
	if err != nil {
		return fmt.Errorf("connect to encoder: %w", err)
	}
	defer conn.Close()
	return feed.publish(server, conn, 10*time.Second)
}
