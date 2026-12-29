FROM golang:1.27.4-bookworm AS build
COPY main.go /src/main.go
RUN CGO_ENABLED=0 go build -trimpath -o /echo /src/main.go

FROM scratch
COPY --from=build /echo /echo
USER 65532:65532
ENTRYPOINT ["/echo"]
