package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

func main() {
	if len(os.Args) != 3 {
		fmt.Fprintln(os.Stderr, "Usage: bash load-test.sh TPS SECONDS")
		os.Exit(2)
	}
	rate, err1 := strconv.Atoi(os.Args[1])
	seconds, err2 := strconv.Atoi(os.Args[2])
	if err1 != nil || err2 != nil || rate < 1 || rate > 2000 || seconds < 1 || seconds > 900 {
		fmt.Fprintln(os.Stderr, "Use 1-2000 TPS and 1-900 seconds")
		os.Exit(2)
	}
	k, e := os.ReadFile("state/test.key")
	if e != nil {
		panic(e)
	}
	pool := x509.NewCertPool()
	cert, _ := os.ReadFile("state/tls/demo.crt")
	if !pool.AppendCertsFromPEM(cert) {
		panic("certificate")
	}
	client := http.Client{Transport: &http.Transport{MaxIdleConnsPerHost: 100, MaxConnsPerHost: 100, TLSClientConfig: &tls.Config{RootCAs: pool}, ForceAttemptHTTP2: true, DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, network, "127.0.0.1:8443")
	}}, Timeout: 3 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	var wg sync.WaitGroup
	n := rate * seconds
	status := make([]int, n)
	lat, starts, ends := make([]float64, n), make([]float64, n), make([]float64, n)
	t := time.Now()
	for i := 0; i < n; i++ {
		time.Sleep(time.Until(t.Add(time.Duration(i) * time.Second / time.Duration(rate))))
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			req, _ := http.NewRequest("GET", "https://cp-api.localhost:8443/echo/1.0/ping", nil)
			req.Header.Set("X-API-Key", strings.TrimSpace(string(k)))
			a := time.Now()
			starts[i] = a.Sub(t).Seconds()
			res, err := client.Do(req)
			if err == nil {
				var b struct{ Backend, Path string }
				body, err := io.ReadAll(res.Body)
				res.Body.Close()
				status[i] = res.StatusCode
				if res.StatusCode == 200 && (err != nil || json.Unmarshal(body, &b) != nil || b.Backend != "echo" || b.Path != "/ping") {
					status[i] = -1
				}
			}
			ends[i] = time.Since(t).Seconds()
			lat[i] = time.Since(a).Seconds() * 1000
		}(i)
	}
	wg.Wait()
	m := map[int]int{}
	window := 0
	var ok []float64
	var maxlag float64
	for i, s := range status {
		m[s]++
		if s == 200 {
			ok = append(ok, lat[i])
			if ends[i] < float64(seconds) {
				window++
			}
		}
		maxlag = max(maxlag, starts[i]*1000-float64(i)*1000/float64(rate))
	}
	sort.Float64s(ok)
	fmt.Printf("elapsed=%s status=%v valid=%d failed=%d within_%ds=%d TPS=%.2f max_send_lag_ms=%.2f\n", time.Since(t), m, len(ok), n-len(ok), seconds, window, float64(window)/float64(seconds), maxlag)
	if len(ok) > 0 {
		for _, p := range []int{50, 95, 99, 100} {
			fmt.Printf("p%d=%.3f ms\n", p, ok[(len(ok)*p-1)/100])
		}
	}
	if len(ok) != n {
		os.Exit(1)
	}
}
