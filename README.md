# DomainLab

**Version 1.0.0**

<a href="https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fnicferr%2FDomainLab%2Fv1.0.0%2Fdeploy%2Fazuredeploy.json/uiFormDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fnicferr%2FDomainLab%2Fv1.0.0%2Fdeploy%2FuiFormDefinition.json" target="_blank" rel="noopener noreferrer"><img src="https://aka.ms/deploytoazurebutton" alt="Deploy to Azure"></a>

DomainLab is an educational project for deploying a Windows Server **Active Directory Domain Services (AD DS)** lab in Microsoft Azure.

It is designed for IT professionals, trainers and students who want to set up a working Active Directory environment without manually installing and configuring each virtual machine. The lab is deployed using an ARM template and a custom deployment wizard in the Azure portal.

## Architecture

![DomainLab architecture: domain controller, optional member servers and Windows 11 clients in a private Azure network, with Azure Bastion and NAT Gateway](docs/domainlab-architecture.svg)

DomainLab creates a new Active Directory forest with one required domain controller and DNS server (DC1) and an optional additional writable domain controller (DC2). You can optionally deploy up to five member servers and five Windows 11 clients, automatically joined to the domain.

All virtual machines have private IP addresses only. **Azure Bastion Basic** provides concurrent remote desktop access from the Azure portal using its dedicated subnet and a separate static Standard public IP address, while **Azure NAT Gateway** provides outbound internet connectivity. Each tier subnet has its own network security group and uses the same NAT Gateway for outbound access. Azure Bastion has a fourth, dedicated subnet.

## Lab configuration

| Setting | Default value |
| --- | --- |
| Active Directory domain | contoso.local |
| NetBIOS domain name | CONTOSO |
| Primary domain controller | DC1 (10.10.10.10) |
| Additional domain controller (optional) | DC2 (10.10.10.11) |
| Member servers (optional) | SRV1 to SRV5 |
| Windows clients (optional) | CL1 to CL5 |
| Virtual network | 10.10.0.0/16 |
| Tier0 (domain controllers) | 10.10.10.0/24 |
| Tier1 (member servers) | 10.10.1.0/24 |
| Tier2 (clients) | 10.10.2.0/24 |
| AzureBastionSubnet | 10.10.3.0/26 |
| OS disk (all VMs) | Premium SSD (Premium_LRS) |
| AD DS data disk per DC | 10 GiB Standard SSD, host caching None |
| Virtual machine size | Standard_E2s_v6 (2 vCPUs, 16 GiB RAM) |
| Server operating system | Windows Server 2025 Datacenter |
| Client operating system | Windows 11 Pro, version 26H2 |

The wizard allows you to customize these settings and select other compatible virtual machine sizes available in your Azure region.

For both domain controllers and member servers, you can choose Windows Server 2025 or 2022 Datacenter, including Azure Edition. For the clients, you can choose Windows 11 Pro or Enterprise, version 26H2 or 25H2.

The **Azure Hybrid Benefit** option applies to all Windows Server VMs created or configured by the deployment. Enable it only if you have sufficient eligible licenses. Windows 11 deployment requires confirmation of your Windows client licensing eligibility.

## Active Directory tiering

The separate subnets provide a starting point for illustrating the <a href="https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/tier-model?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">AD DS tier model</a>. Tier 0 hosts the identity infrastructure, Tier 1 hosts member servers, and Tier 2 hosts workstations.

This is a teaching baseline, not an enforced tiering policy. The NSGs retain the Azure default rules, including traffic within the virtual network, and the lab uses shared administrator credentials for setup. To implement real tier separation, configure distinct administrative accounts and groups, privileged access workstations, logon restrictions and appropriate network policies. Do not use shared credentials across tiers in production.

Each domain controller has a persistent 10 GiB Standard SSD data disk with host caching disabled. The promotion script initializes it as NTFS and stores NTDS.dit, transaction logs and SYSVOL on it, following the <a href="https://learn.microsoft.com/en-us/azure/architecture/reference-architectures/identity/adds-extend-domain?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">Microsoft Azure AD DS reference architecture</a>. The small disk is sized for a lab. The forest and domain functional levels are Windows Server 2016 to support mixed Windows Server 2022 and 2025 DCs. When mixing versions, deploy Windows Server 2025 as DC1 before adding a Windows Server 2022 replica; introducing a newer DC into an older forest can require AD schema preparation and extra privileges.

## Prerequisites

You need an Azure subscription with permission to deploy compute and networking resources, sufficient regional VM quota, and eligible Windows licenses where required. Select a region that supports Azure Bastion Basic and the requested VM sizes and images. Choose sizes that support Premium SSD managed disks.

The lab uses a shared administrator password (at least 12 characters) and a separate Directory Services Restore Mode (DSRM) password (at least 8 characters). Both must meet the specified complexity requirements. Do not reuse production credentials.

## Deploy DomainLab

Click **Deploy to Azure** at the top of this page to open the custom deployment wizard in the Azure portal. Both JSON definitions are retrieved from the version 1.0.0 release tag.

The custom deployment wizard guides you through three steps:

1. **Domain controller** — Configure the domain, administrator credentials, operating system, VM size, tier subnets and optional additional domain controller.
2. **Member servers** — Choose whether to deploy additional servers, then specify their number, names, operating systems and sizes.
3. **Windows clients** — Choose whether to deploy domain-joined Windows 11 computers and configure each client.

Review your choices and start the deployment.

### Deploy using Azure Template Specs

You can store the template and its custom form in your Azure subscription using <a href="https://learn.microsoft.com/en-us/azure/azure-resource-manager/templates/template-specs-create-portal-forms?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">Azure Template Specs</a>.

Clone the repository at the release tag so that the ARM template and the custom form match, then open a terminal in the project directory with Azure CLI installed:

```powershell
git clone --branch v1.0.0 https://github.com/nicferr/DomainLab.git
cd DomainLab
az login
az account show -o table
az group create --name rg-domainlab-templates --location italynorth

az ts create --name DomainLab --version 1.0.0 --resource-group rg-domainlab-templates --location italynorth --template-file deploy/azuredeploy.json --ui-form-definition deploy/uiFormDefinition.json
```

Open **Template Specs** in the Azure portal, select **DomainLab**, choose the version you created and click **Deploy**. Use a dedicated resource group for a new lab, for example `rg-domainlab-test`. The wizard does not require an empty resource group or query its resource inventory. Ensure that the names of the resources to create do not conflict with existing resources.

The template spec stores the deployment definition; creating it does not deploy the virtual machines.

For a new lab, Azure Bastion Basic and DC1 are provisioned in parallel. After DC1 initiates promotion and Bastion provisioning completes, the template configures the VNet DNS list (DC1, and DC2 if requested). The DC2, member server and client NICs and VMs can then deploy concurrently, without waiting for DC2 promotion. The replica promotion and member join scripts wait for DC1 to become reachable after its scheduled restart.

All domain controllers deployed by this template have static private IP allocation on their Azure network interfaces. Windows receives the reserved addresses through Azure DHCP; do not manually configure static IPv4 inside the guest OS. Member machines use dynamic Azure IP allocation.

### Add machines to an existing lab

You can extend a healthy DomainLab deployment by selecting **Add machines to an existing DomainLab** on the first page of the wizard.

Use the same lab resource group, region, DNS domain name and primary domain controller name. Supply the existing domain administrator account name and password. The wizard hides the NetBIOS name in existing-lab mode; it authenticates using the implicit UPN (for example, labadmin@contoso.local). The NetBIOS name is required only when creating a new forest. Select only the new member servers or clients you want to add, using unique computer names.

Use this mode only with a healthy tiered DomainLab (version 1.0.0). It does not recreate DC1, Bastion or NAT Gateway. To add one additional domain controller per deployment, select **Deploy additional domain controller**, give it a unique name (for example DC3 or DC4) and available Tier0 IP address, and enter a DSRM password for the new DC. The template reads DC1's actual NIC IP, preserves the lab subnet address ranges and merges the current VNet DNS server list with the additional DC IP using ARM `union()`, preserving the existing order and removing duplicates. This path assumes the original DomainLab network layout and associations have not been customized outside the template. Before adding another DC, verify that the VNet DNS list contains the existing domain DNS servers, that the new computer names and IP addresses are unused and that regional quota is sufficient. The wizard does not query Azure to validate these conditions. Existing single-subnet labs are not automatically migrated. If the DNS list was previously altered, restore any missing domain DNS server IPs before deployment. Renew DHCP leases on affected existing VMs that inherit VNet DNS settings (on Windows, run `ipconfig /renew`); per-NIC DNS overrides are not changed by this operation.

For an optional resource inventory check before deploying a new lab:

```powershell
az resource list --resource-group rg-domainlab-test --query "length(@)" -o tsv
```

The result is the number of resources currently in the group. A dedicated group is recommended for easy lab cleanup, but an empty group is not required.

## Verify the deployment

For a first test, deploy only the domain controller. After it has restarted, connect using Azure Bastion or run PowerShell through **Run command** in the Azure portal:

```powershell
Get-Content C:\ProgramData\DomainLab\state.txt
Get-ADDomain
```

The expected status is `READY`. If you deploy an additional DC, verify all domain controllers after their scheduled restarts:

```powershell
Get-ADDomainController -Filter * | Select-Object Name, IPv4Address, IsGlobalCatalog
repadmin /replsummary
Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters' |
    Select-Object 'DSA Database file', 'Database log files path'
Get-SmbShare SYSVOL | Select-Object Path
```

Check that NTDS and SYSVOL are on the ADDS data volume rather than the OS disk.

For each member server or client, wait for the domain-join restart and check its membership:

```powershell
Get-CimInstance Win32_ComputerSystem | Select-Object Name, Domain, PartOfDomain
Test-ComputerSecureChannel
```

The computer should report domain membership and a working secure channel.

## Deployment outputs

Select the completed deployment in **Resource group > Deployments > Outputs**. The template exposes only the most useful values for follow-up automation:

| Output | Purpose |
| --- | --- |
| `domainName` | DNS name for domain join and AD administration scripts |
| `primaryDomainControllerIp` | Private IP of DC1, for DNS and domain configuration |
| `secondaryDomainControllerIp` | Private IP of the additional DC, returned only when it is deployed in this operation (output name retained for compatibility) |
| `virtualNetworkId` | Resource ID used to reference the VNet in subsequent deployments |
| `natPublicIp` | Actual public IP address used for outbound internet connectivity |

These outputs demonstrate parameters, conditional outputs, `resourceId()` and `reference()` without exposing passwords or claiming AD DS health.

```powershell
az deployment group show --resource-group rg-domainlab-test --name <deployment-name> --query properties.outputs -o json
```

See <a href="https://learn.microsoft.com/en-us/azure/azure-resource-manager/templates/outputs?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">Outputs in ARM templates</a>.

## Project files

| Path | Purpose |
| --- | --- |
| `deploy/azuredeploy.json` | ARM template defining the Azure resources and their configuration |
| `deploy/uiFormDefinition.json` | Custom multi-step deployment wizard |
| `scripts/` | Readable PowerShell source for AD DS installation and domain join |

The **ARM template** defines the resources and their dependencies. The **form definition** defines the portal controls, validation and mapping of user input to template parameters. **Template Specs** stores both files as a versioned Azure resource, allowing the wizard to be deployed and shared through Azure RBAC.

The PowerShell scripts are embedded in the ARM template, so the deployment does not require separate script hosting. If you modify the scripts, update the corresponding embedded code in the ARM template as well.

## Costs and cleanup

Azure charges apply to the virtual machines, managed disks, NAT Gateway, Azure Bastion Basic and both public IP addresses. Bastion Basic is billed while deployed, even when no session is active.

When you have finished working with the lab, delete its dedicated resource group if you no longer need any of its resources. Keep the Template Specs resource group if you want to deploy the lab again.

DomainLab is intended for training and testing, not production environments.

## References

- <a href="https://learn.microsoft.com/en-us/azure/bastion/bastion-sku-comparison?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">Azure Bastion SKUs</a>
- <a href="https://learn.microsoft.com/en-us/azure/virtual-machines/windows/hybrid-use-benefit-licensing?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">Azure Hybrid Benefit for Windows Server</a>
- <a href="https://learn.microsoft.com/en-us/azure/virtual-machines/windows/windows-desktop-multitenant-hosting-deployment?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">Windows client licensing for Azure virtual machines</a>

Related articles on ICTPower.it (in Italian):

- <a href="https://www.ictpower.it/sistemi-operativi/active-directory-authentication-policies-authentication-policy-silos-e-active-directory-tier-model.htm" target="_blank" rel="noopener noreferrer">Active Directory – Authentication Policies, Authentication Policy Silos e Active Directory Tier model</a>

- <a href="https://www.ictpower.it/guide/azure-resource-manager-templates-deployment-con-un-clic.htm" target="_blank" rel="noopener noreferrer">Azure Resource Manager templates – Deployment con un clic!</a>
- <a href="https://www.ictpower.it/cloud/creare-e-configurare-domain-controller-in-microsoft-azure.htm" target="_blank" rel="noopener noreferrer">Creare e configurare domain controller in Microsoft Azure</a>

## License

The original DomainLab source code is available under the <a href="LICENSE" target="_blank" rel="noopener noreferrer">MIT License</a>. Microsoft Azure architecture icons embedded in the diagram are third-party assets and remain subject to Microsoft’s <a href="https://learn.microsoft.com/en-us/azure/architecture/icons/?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">icon usage guidance</a>; they are not covered by the MIT License.

## Author

**Nicola Ferrini** — <a href="https://www.ictpower.it/author/nic" target="_blank" rel="noopener noreferrer">My articles on ICTPower.it</a>

The architecture diagram uses <a href="https://learn.microsoft.com/en-us/azure/architecture/icons/?WT.mc_id=AZ-MVP-4032167" target="_blank" rel="noopener noreferrer">official Microsoft Azure architecture icons</a>.
