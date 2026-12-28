from flask import Flask

app = Flask(__name__)

@app.route('/')
def hello_world():
    return 'Hello from inside a Docker Container!\nProject 2 CI/CD demo.\n'

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=8080)
