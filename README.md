# Azure Gaming VM

This repository deploys a Windows 10 gaming VM in Azure using the ARM template
in `src/azuredeploy.json`. The VM uses an NVIDIA A10 GPU, installs the NVIDIA
driver, and has networking rules for Remote Desktop, Parsec, and Sunshine /
Moonlight.

## Deploy

Prerequisites: Bash, Python 3, the [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli),
an Azure subscription, and quota/availability for the selected GPU VM size
in your chosen region.

1. Sign in and, if needed, select the subscription:

   ```bash
   az login
   az account set --subscription "<subscription-name-or-id>"
   ```

2. From the repository directory, run the deployment script:

   ```bash
   chmod +x deploy_vm.sh
   ./deploy_vm.sh
   ```

   The script detects your public IPv4 address and offers it as the default
   source address; press Enter to allow that address only, or enter an IPv4
   CIDR range. It lists available Azure regions in the UK, US, Poland/Europe,
   and South Africa, then prompts you to choose one. It lists the available
   `Standard_N` VM sizes for that region and prompts for a VM size (press Enter
   to use `Standard_NV6ads_A10_v5`). Availability and quota still depend on your
   subscription. The resource group is created as `rg-gaming-<region>`.
   The script prompts for a Windows administrator username (press Enter to use
   `vm-admin`) and password. Leave the password blank to have the script
   generate a secure one; a manually entered password must be confirmed. After
   deployment, the script prints the VM's public IP, username, and password for
   Remote Desktop access, along with the generated VM resource name. Keep the
   printed password secure. Resource names use the
   `gaming-vm-<resource-type>-<unique-suffix>` format (for example,
   `gaming-vm-iface-<suffix>` and `gaming-vm-disk-<suffix>`); the VM itself uses
   `gaming-vm-<unique-suffix>`. Names are stable within this resource group.

## Connect and play

Connect to the printed public IP with Remote Desktop (Windows Remote Desktop
Connection, or Microsoft Windows App on macOS) and the administrator credentials
you supplied. Complete Windows setup and install the games and any launchers
you want to use.

For game streaming, install and configure a streaming host such as Sunshine or
Parsec inside Windows, then install its corresponding client on your local
device (Moonlight for Sunshine). The ARM template opens the required inbound
ports, but does not install or configure these streaming applications.

**Network security:** all inbound network rules are restricted to the source
IPv4 address or CIDR entered during deployment. If your public IP changes,
update the NSG rules to avoid losing access.

## Manage costs

When finished, deallocate the VM to stop compute charges while retaining its
disks and configuration:

```bash
az vm deallocate --resource-group "<resource group created by deploy_vm.sh>" --name "<VM name printed by deploy_vm.sh>"
```

Start it again when needed:

```bash
az vm start --resource-group "<resource group created by deploy_vm.sh>" --name "<VM name printed by deploy_vm.sh>"
```

To remove the VM and all resources created for it, delete the resource group:

```bash
az group delete --name "<resource group created by deploy_vm.sh>" --yes --no-wait
```
