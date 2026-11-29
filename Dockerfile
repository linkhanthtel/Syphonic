# syntax=docker/dockerfile:1
#
# Syphonic container image. Two stages:
#   build  - the full .NET SDK compiles and publishes the app (about 900 MB, thrown away afterwards)
#   final  - only the ASP.NET runtime plus the published files (about 130 MB), which is what ships
#
# Build:  docker build -t syphonic .
# Run:    docker compose up   (see compose.yaml and docs/DOCKER.md)

ARG DOTNET_VERSION=10.0

# ---------- Stage 1: build ----------
# --platform=$BUILDPLATFORM runs the SDK natively on your machine (fast on Apple Silicon) even when
# the image is being built for a different CPU, such as amd64 for a cloud server.
FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:${DOTNET_VERSION} AS build
ARG TARGETARCH
WORKDIR /src

# Restore first, from the project file alone. This layer is reused from cache until the package
# list changes, so editing a page does not download every NuGet package again.
COPY Syphonic.csproj ./
RUN --mount=type=cache,id=nuget,target=/root/.nuget/packages \
    dotnet restore -a $TARGETARCH

# Then the source. .dockerignore keeps bin/, obj/, the local database and secrets out.
COPY . .
RUN --mount=type=cache,id=nuget,target=/root/.nuget/packages \
    dotnet publish -c Release -a $TARGETARCH --no-restore -o /app/publish /p:UseAppHost=false

# ---------- Stage 2: runtime ----------
FROM mcr.microsoft.com/dotnet/aspnet:${DOTNET_VERSION} AS final
WORKDIR /app

# The database and the sign-in keys live in /app/data, which is mounted as a volume so they survive
# rebuilds. The folder is created here and handed to the non-root "app" user ($APP_UID comes from
# the base image) so a fresh volume starts with the right owner.
RUN mkdir -p /app/data/keys && chown -R $APP_UID:$APP_UID /app/data

COPY --from=build /app/publish .

ENV ASPNETCORE_HTTP_PORTS=8080 \
    ConnectionStrings__DefaultConnection="Data Source=/app/data/syphonic.db" \
    DataProtection__KeysPath=/app/data/keys \
    DOTNET_CLI_TELEMETRY_OPTOUT=1

# Never run as root inside the container.
USER $APP_UID

EXPOSE 8080

# The image has no curl, so the check uses bash's built-in TCP support to call /healthz.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD bash -c 'exec 3<>/dev/tcp/127.0.0.1/8080 && printf "GET /healthz HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n" >&3 && grep -q "200 OK" <&3' || exit 1

ENTRYPOINT ["dotnet", "Syphonic.dll"]
