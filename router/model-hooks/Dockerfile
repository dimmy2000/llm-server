# model-hooks — трансформ-шов перед llama-swap (ADR-0010).
#
# Статический бинарник (CGO_ENABLED=0, только stdlib — внешних зависимостей у
# модуля нет, сборка не требует сети) + финальный `scratch`: образ ~9.3 МБ,
# рантайм-зависимостей нет. Конфиг — маунтом из репозитория (см. compose),
# правка конфига не требует пересборки.
#
# Сборка: docker compose build model-hooks   (из router/)

FROM golang:1.25-alpine AS build
WORKDIR /src
# go.mod отдельно: пока исходники не менялись, слой загрузки модулей из кэша.
COPY go.mod ./
RUN go mod download
COPY *.go ./
ARG VERSION=dev
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath \
      -ldflags "-s -w -X main.version=${VERSION}" \
      -o /out/modelhooks .

FROM scratch
COPY --from=build /out/modelhooks /modelhooks
# Для https-upstream сюда же понадобится COPY --from=build /etc/ssl/certs/ca-certificates.crt
# /etc/ssl/certs/; сейчас upstream — http внутри docker-сети.
EXPOSE 8080
USER 65534:65534
ENTRYPOINT ["/modelhooks"]
