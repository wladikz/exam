Vagrant.configure("2") do |config|
  proxy_url = ENV.fetch("LAB_PROXY_URL", "http://10.0.2.2:3128")
  no_proxy = "localhost,127.0.0.1,::1,controller,compute,builder,192.168.56.0/24"
  builder_cpus = Integer(ENV.fetch("BUILDER_CPUS", "8"))
  builder_memory = Integer(ENV.fetch("BUILDER_MEMORY_MB", "16384"))

  config.vm.box = "bento/ubuntu-24.04"

  # Shared workspace and build artifacts for all machines.
  config.vm.synced_folder ".", "/vagrant"
  config.vm.synced_folder "./artifacts", "/artifacts", create: true
  config.vm.synced_folder "./logs", "/logs", create: true

  config.vm.provider "virtualbox" do |vb|
    vb.linked_clone = true
  end

  config.vm.define "builder" do |builder|
    builder.vm.hostname = "builder"
    builder.vm.network "private_network", ip: "192.168.56.11"

    builder.vm.provider "virtualbox" do |vb|
      vb.name = "slurm-builder"
      vb.memory = builder_memory
      vb.cpus = builder_cpus
    end

    builder.vm.provision "shell",
      path: "scripts/configure-proxy.sh",
      env: {
        "PROXY_URL" => proxy_url,
        "NO_PROXY" => no_proxy
      }

    builder.vm.provision "shell",
      path: "scripts/builder-build-slurm.sh",
      env: {
        "BUILD_LOG_DIR" => "/logs"
      }
  end

  config.vm.define "controller" do |controller|
    controller.vm.hostname = "controller"
    controller.vm.network "private_network", ip: "192.168.56.10"

    controller.vm.provider "virtualbox" do |vb|
      vb.name = "slurm-controller"
      vb.memory = 4096
      vb.cpus = 2
    end

    controller.vm.provision "shell",
      path: "scripts/configure-proxy.sh",
      env: {
        "PROXY_URL" => proxy_url,
        "NO_PROXY" => no_proxy
      }

    controller.vm.provision "shell",
      path: "scripts/install-salt-from-apt.sh",
      env: {
        "INSTALL_SALT_MASTER" => "1",
        "SALT_MINION_MASTER" => "127.0.0.1",
        "SALT_MINION_ID" => "controller",
        "SALT_GRAIN_ROLE" => "controller"
      }

    controller.vm.provision :salt do |salt|
      salt.bootstrap_script = "scripts/bootstrap-salt-noble.sh"
      salt.install_master = true
      salt.install_type = "stable"
      salt.minion_id = "controller"
      salt.masterless = false
      salt.run_highstate = false
      salt.grains = {
        "role" => "controller"
      }
      salt.bootstrap_options = "-P"
      salt.verbose = true
      salt.colorize = true
      salt.state_top = "salt/states/top.sls"
      salt.states_path = ["salt/states"]
      salt.pillar_path = ["salt/pillar"]
    end

    controller.vm.provision "shell", inline: <<-SHELL
      set -euo pipefail
      sudo salt-call --local \
        --file-root=/vagrant/salt/states \
        --pillar-root=/vagrant/salt/pillar \
        state.apply controller
    SHELL
  end

  config.vm.define "compute" do |compute|
    compute.vm.hostname = "compute"
    compute.vm.network "private_network", ip: "192.168.56.12"

    compute.vm.provider "virtualbox" do |vb|
      vb.name = "slurm-compute"
      vb.memory = 4096
      vb.cpus = 2
    end

    compute.vm.provision "shell",
      path: "scripts/configure-proxy.sh",
      env: {
        "PROXY_URL" => proxy_url,
        "NO_PROXY" => no_proxy
      }

    compute.vm.provision "shell",
      path: "scripts/install-salt-from-apt.sh",
      env: {
        "SALT_MINION_MASTER" => "192.168.56.10",
        "SALT_MINION_ID" => "compute",
        "SALT_GRAIN_ROLE" => "compute"
      }

    compute.vm.provision :salt do |salt|
      salt.bootstrap_script = "scripts/bootstrap-salt-noble.sh"
      salt.install_master = false
      salt.install_type = "stable"
      salt.minion_id = "compute"
      salt.minion_config = "salt/minion"
      salt.masterless = false
      salt.bootstrap_options = "-A 192.168.56.10 -i compute -P"
      salt.run_highstate = false
      salt.grains = {
        "role" => "compute"
      }
      salt.verbose = true
      salt.colorize = true
      salt.state_top = "salt/states/top.sls"
      salt.states_path = ["salt/states"]
      salt.pillar_path = ["salt/pillar"]
    end

    compute.vm.provision "shell", inline: <<-SHELL
      set -euo pipefail
      sudo salt-call --local \
        --file-root=/vagrant/salt/states \
        --pillar-root=/vagrant/salt/pillar \
        state.apply compute
    SHELL
  end
end
