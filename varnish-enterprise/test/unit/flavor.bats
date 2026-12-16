#!/usr/bin/env bats

load _helpers

@test "Flavor: Enterprise chart is flagged as enterprise" {
    cd "$(chart_dir)"
    local actual=$(yq -r '.annotations.flavor' Chart.yaml)
    [ "${actual}" == "enterprise" ]
}

@test "Flavor: chart metadata has home, sources and icon" {
    cd "$(chart_dir)"

    local actual=$(yq -r '.home' Chart.yaml | tee -a /dev/stderr)
    [ "${actual}" == "https://www.varnish-software.com" ]

    local actual=$(yq -r '.sources[0]' Chart.yaml | tee -a /dev/stderr)
    [ "${actual}" == "https://github.com/varnish/helm-varnish" ]

    local actual=$(yq -r '.icon' Chart.yaml | tee -a /dev/stderr)
    [[ "${actual}" == https://docs.varnish-software.com/* ]]

    # varnish.com is not a Varnish Software domain
    for field in '.home' '.sources[]' '.icon'; do
        local actual=$(yq -r "${field}" Chart.yaml | tee -a /dev/stderr)
        [[ "${actual}" != *varnish.com* ]]
    done
}
