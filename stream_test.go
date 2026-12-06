package main

import (
	"bytes"
	"testing"

	"github.com/bluenviron/gortsplib/v4"
	"github.com/bluenviron/gortsplib/v4/pkg/base"
)

func TestReadAccessUnitUsesEncoderTimestamp(t *testing.T) {
	// Six bytes of Annex B data follow the four little-endian header words.
	frame := []byte{
		6, 0, 0, 0, 0x78, 0x56, 0x34, 0x12, 3, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 1, 0x65, 0x80,
	}
	au, timestamp, err := readAccessUnit(bytes.NewReader(frame))
	if err != nil {
		t.Fatal(err)
	}
	if timestamp != 0x12345678 || len(au) != 1 || !bytes.Equal(au[0], frame[20:]) {
		t.Fatalf("decoded timestamp %#x, NAL units %x", timestamp, au)
	}
}

func TestPlaybackPath(t *testing.T) {
	u, err := base.ParseURL("rtsp://192.168.75.2/stream1")
	if err != nil {
		t.Fatal(err)
	}
	feed := &videoFeed{}
	describe := &gortsplib.ServerHandlerOnDescribeCtx{Path: u.Path}
	if res, _, _ := feed.OnDescribe(describe); res.StatusCode != base.StatusServiceUnavailable {
		t.Fatalf("before first frame: got %v", res.StatusCode)
	}
	feed.stream = &gortsplib.ServerStream{}
	if res, stream, _ := feed.OnDescribe(describe); res.StatusCode != base.StatusOK || stream != feed.stream {
		t.Fatalf("DESCRIBE %s: got %v", u.Path, res.StatusCode)
	}
	if res, stream, _ := feed.OnSetup(&gortsplib.ServerHandlerOnSetupCtx{Path: u.Path}); res.StatusCode != base.StatusOK || stream != feed.stream {
		t.Fatalf("SETUP %s: got %v", u.Path, res.StatusCode)
	}
	if res, _, _ := feed.lookup("/stream2"); res.StatusCode != base.StatusNotFound {
		t.Fatalf("unconfigured stream: got %v", res.StatusCode)
	}
}
