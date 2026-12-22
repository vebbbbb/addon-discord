package botsync

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/vebbbbb/addon-discord/companion/internal/savedvars"
)

const sv = `
NavtokDiscordDB = {
["chars"] = {
["Kjell-Forever"] = {
["name"] = "Kjell",
["realm"] = "Forever",
["class"] = "MAGE",
["classId"] = 8,
["profJson"] = "{\"profs\":[{\"name\":\"Alchemy\",\"rank\":300,\"recipes\":[{\"id\":17635,\"n\":\"Flask of the Titans\"}]}],\"share\":true,\"v\":1}",
},
["Rune-Forever"] = {
["name"] = "Rune",
["profJson"] = "not json",
},
["Old-Forever"] = {
["name"] = "Old",
},
},
}
`

func TestCharactersAndUpload(t *testing.T) {
	g, err := savedvars.Parse(sv)
	if err != nil {
		t.Fatal(err)
	}
	chars := Characters(g)
	if len(chars) != 1 || chars[0].Char != "Kjell" || chars[0].ClassID != 8 {
		t.Fatalf("%+v", chars)
	}
	body, _ := chars[0].Body()
	if !strings.Contains(string(body), `"data":{"profs":[{"name":"Alchemy"`) || !strings.Contains(string(body), `"char":"Kjell"`) {
		t.Fatal(string(body))
	}
	var gotAuth, gotBody string
	status := 200
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		b, _ := io.ReadAll(r.Body)
		gotBody = string(b)
		w.WriteHeader(status)
	}))
	defer srv.Close()
	c := NewClient(srv.URL, "k3y")
	if err := c.Upload(context.Background(), body); err != nil {
		t.Fatal(err)
	}
	if gotAuth != "Bearer k3y" || gotBody != string(body) {
		t.Fatalf("%q %q", gotAuth, gotBody)
	}
	status = 401
	if err := c.Upload(context.Background(), body); !IsPermanent(err) {
		t.Fatalf("401 must be permanent: %v", err)
	}
	status = 503
	if err := c.Upload(context.Background(), body); err == nil || IsPermanent(err) {
		t.Fatalf("503 must be transient: %v", err)
	}
	if ValidURL("http://evil.example/upload") || !ValidURL("https://europe-west1-x.cloudfunctions.net/upload") {
		t.Fatal("ValidURL")
	}
	if err := NewClient("http://evil.example/u", "k").Upload(context.Background(), body); !IsPermanent(err) {
		t.Fatal("plain http to a remote host must be refused")
	}
}

func TestTransportErrorHidesURL(t *testing.T) {
	c := NewClient("https://127.0.0.1:1/upload?secret=abc", "k")
	err := c.Upload(context.Background(), []byte("{}"))
	if err == nil || strings.Contains(err.Error(), "secret") {
		t.Fatalf("%v", err)
	}
}
