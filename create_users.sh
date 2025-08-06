#!/bin/bash

# Script to create a user on multiple machines with sudo privileges
# Usage: ./create_users.sh <username> [machine1] [machine2] ... [machineN]
#        ./create_users.sh --reset-password <username> [machine1] [machine2] ... [machineN]
# If no machines are provided, edit the MACHINES array below

set -e

# Configuration
MACHINES=(
    # Add your default machines here
    rac1
    rac2
    flow-prd
    flow-tomo-stg
    flow-micro
)

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored output
print_status() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to generate a random password
generate_password() {
    local length=${1:-16}
    # Generate a random password with letters, numbers, and special characters
    openssl rand -base64 32 | tr -d "=+/" | cut -c1-${length}
}

# Function to reset password on a remote machine
reset_password_on_machine() {
    local machine=$1
    local username=$2
    local password=$3
    
    print_status "Resetting password for user '$username' on $machine..."
    
    # Create the password reset script to run remotely
    local remote_script="
        # Check if user exists
        if ! id '$username' &>/dev/null; then
            echo 'User $username does not exist'
            exit 1
        fi
        
        # Test sudo access first
        if ! sudo -n true 2>/dev/null; then
            echo 'Error: This script requires passwordless sudo access. Please configure sudo NOPASSWD for your user.'
            exit 1
        fi
        
        # Set the new password
        if ! echo '$username:$password' | sudo chpasswd 2>/dev/null; then
            echo 'Failed to reset password - chpasswd command failed'
            exit 1
        fi
        
        # Force password change on first login (optional - comment out if not desired)
        # sudo chage -d 0 '$username'
        
        echo 'Password reset successfully for user $username'
    "
    
    # Execute the script on the remote machine
    local ssh_output
    if ssh_output=$(ssh "$machine" "$remote_script" 2>&1); then
        print_success "Password reset successfully for user '$username' on $machine"
        # Show any output from the remote script
        if [[ -n "$ssh_output" ]]; then
            echo "    Output: $ssh_output"
        fi
        return 0
    else
        print_error "Failed to reset password for user '$username' on $machine"
        # Show the actual error message from the remote script
        if [[ -n "$ssh_output" ]]; then
            echo "    Error details: $ssh_output"
        fi
        return 1
    fi
}

# Function to create user on a remote machine
create_user_on_machine() {
    local machine=$1
    local username=$2
    local password=$3
    
    print_status "Creating user '$username' on $machine..."
    
    # Create the user creation script to run remotely
    local remote_script="
        # Check if user already exists
        if id '$username' &>/dev/null; then
            echo 'User $username already exists'
            exit 1
        fi
        
        # Test sudo access first
        if ! sudo -n true 2>/dev/null; then
            echo 'Error: This script requires passwordless sudo access. Please configure sudo NOPASSWD for your user.'
            exit 1
        fi
        
        # Create the user
        if ! sudo useradd -m -s /bin/bash '$username' 2>/dev/null; then
            echo 'Failed to create user - useradd command failed'
            exit 1
        fi
        
        # Set the password
        if ! echo '$username:$password' | sudo chpasswd 2>/dev/null; then
            echo 'Failed to set password - chpasswd command failed'
            exit 1
        fi
        
        # Add user to sudo group (try different group names based on the system)
        if getent group sudo >/dev/null 2>&1; then
            # Ubuntu/Debian systems typically use 'sudo' group
            if ! sudo usermod -aG sudo '$username' 2>/dev/null; then
                echo 'Failed to add user to sudo group - usermod command failed'
                exit 1
            fi
        elif getent group wheel >/dev/null 2>&1; then
            # RHEL/CentOS/Fedora systems typically use 'wheel' group
            if ! sudo usermod -aG wheel '$username' 2>/dev/null; then
                echo 'Failed to add user to wheel group - usermod command failed'
                exit 1
            fi
        elif getent group admin >/dev/null 2>&1; then
            # Some older systems use 'admin' group
            if ! sudo usermod -aG admin '$username' 2>/dev/null; then
                echo 'Failed to add user to admin group - usermod command failed'
                exit 1
            fi
        else
            echo 'Warning: No known sudo group found (sudo, wheel, or admin). User created without sudo privileges.'
        fi
        
        # Force password change on first login (optional - comment out if not desired)
        # sudo chage -d 0 '$username'
        
        echo 'User $username created successfully'
    "
    
    # Execute the script on the remote machine
    local ssh_output
    if ssh_output=$(ssh "$machine" "$remote_script" 2>&1); then
        print_success "User '$username' created successfully on $machine"
        # Show any output from the remote script
        if [[ -n "$ssh_output" ]]; then
            echo "    Output: $ssh_output"
        fi
        return 0
    else
        print_error "Failed to create user '$username' on $machine"
        # Show the actual error message from the remote script
        if [[ -n "$ssh_output" ]]; then
            echo "    Error details: $ssh_output"
        fi
        return 1
    fi
}

# Function to display usage
usage() {
    echo "Usage: $0 <username> [machine1] [machine2] ... [machineN]"
    echo "       $0 --reset-password <username> [machine1] [machine2] ... [machineN]"
    echo ""
    echo "Arguments:"
    echo "  username         - The username to create/modify on all machines"
    echo "  --reset-password - Reset the password for an existing user"
    echo "  machine(s)       - SSH-accessible machines (optional, uses MACHINES array if not provided)"
    echo ""
    echo "Examples:"
    echo "  $0 newuser server1.com server2.com"
    echo "  $0 newuser user@192.168.1.10 root@server.example.com"
    echo "  $0 --reset-password existinguser server1.com server2.com"
    echo ""
    echo "Note: This script assumes:"
    echo "  - SSH key-based authentication is set up for the target machines"
    echo "  - The connecting user has sudo privileges on the target machines"
    echo "  - The target machines are Linux-based with useradd, usermod, and chpasswd commands"
}

# Main script
main() {
    # Check for reset password flag
    local reset_password=false
    if [[ "$1" == "--reset-password" ]]; then
        reset_password=true
        shift # Remove the flag from arguments
    fi
    
    # Check if username is provided
    if [ $# -lt 1 ]; then
        print_error "Username is required"
        usage
        exit 1
    fi
    
    local username=$1
    shift # Remove username from arguments
    
    # Validate username
    if ! [[ "$username" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
        print_error "Invalid username. Username must start with a letter or underscore and contain only lowercase letters, numbers, underscores, and hyphens."
        exit 1
    fi
    
    # Determine target machines
    local target_machines=()
    if [ $# -gt 0 ]; then
        # Use machines from command line
        target_machines=("$@")
    else
        # Use machines from MACHINES array
        target_machines=("${MACHINES[@]}")
    fi
    
    # Check if we have any machines to work with
    if [ ${#target_machines[@]} -eq 0 ]; then
        print_error "No machines specified. Either provide machines as arguments or edit the MACHINES array in the script."
        usage
        exit 1
    fi
    
    # Generate random password
    local password=$(generate_password 16)
    
    if [ "$reset_password" = true ]; then
        print_status "Generated new random password for user '$username'"
        print_status "Password: $password"
        print_warning "Please save this password securely!"
        echo ""
        
        # Confirm before proceeding
        read -p "Do you want to reset password for user '$username' on ${#target_machines[@]} machine(s)? (y/N): " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            print_status "Operation cancelled"
            exit 0
        fi
        
        # Track results
        local success_count=0
        local failed_machines=()
        
        # Reset password on each machine
        for machine in "${target_machines[@]}"; do
            echo ""
            if reset_password_on_machine "$machine" "$username" "$password"; then
                ((success_count++))
            else
                failed_machines+=("$machine")
            fi
        done
        
        # Summary
        echo ""
        echo "=========================================="
        echo "PASSWORD RESET SUMMARY"
        echo "=========================================="
    else
        print_status "Generated random password for user '$username'"
        print_status "Password: $password"
        print_warning "Please save this password securely!"
        echo ""
        
        # Confirm before proceeding
        read -p "Do you want to create user '$username' on ${#target_machines[@]} machine(s)? (y/N): " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            print_status "Operation cancelled"
            exit 0
        fi
        
        # Track results
        local success_count=0
        local failed_machines=()
        
        # Create user on each machine
        for machine in "${target_machines[@]}"; do
            echo ""
            if create_user_on_machine "$machine" "$username" "$password"; then
                ((success_count++))
            else
                failed_machines+=("$machine")
            fi
        done
        
        # Summary
        echo ""
        echo "=========================================="
        echo "SUMMARY"
        echo "=========================================="
    fi
    print_status "Username: $username"
    print_status "Password: $password"
    print_status "Total machines: ${#target_machines[@]}"
    print_success "Successful: $success_count"
    
    if [ ${#failed_machines[@]} -gt 0 ]; then
        print_error "Failed: ${#failed_machines[@]}"
        print_error "Failed machines: ${failed_machines[*]}"
        exit 1
    else
        if [ "$reset_password" = true ]; then
            print_success "All password resets completed successfully!"
        else
            print_success "All users created successfully!"
        fi
    fi
    
    echo ""
    print_warning "IMPORTANT: Save the password securely and distribute it to the user through a secure channel."
    if [ "$reset_password" = false ]; then
        print_warning "Consider setting up SSH key authentication for the new user."
    fi
}

# Check if script is being sourced or executed
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi