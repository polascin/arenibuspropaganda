@echo off
REM Build the Arenibus static export on Windows.
pushd "%~dp0" || exit /b 1
call npm run build
if errorlevel 1 (
    popd
    exit /b 1
)
popd
echo Build successful. Publish with bash deploy.sh on Linux using the websupport SSH alias.
